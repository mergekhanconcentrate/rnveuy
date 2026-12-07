package jcatracer.targets;

import android.app.Activity;
import android.app.AlertDialog;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageManager;
import android.content.res.Resources;
import android.graphics.Typeface;
import android.os.Bundle;
import android.text.Editable;
import android.text.TextWatcher;
import android.view.View;
import android.view.ViewGroup;
import android.widget.BaseAdapter;
import android.widget.Button;
import android.widget.CheckBox;
import android.widget.CompoundButton;
import android.widget.EditText;
import android.widget.LinearLayout;
import android.widget.ListView;
import android.widget.TextView;
import android.widget.Toast;

import java.io.BufferedReader;
import java.io.InputStreamReader;
import java.util.ArrayList;
import java.util.Collections;
import java.util.Comparator;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;

public class MainActivity extends Activity {

    private static final String MODULE = "/data/adb/modules/jcacryptotracer";
    private static final String TARGETS = MODULE + "/config/targets";
    private static final String OVERLAY = MODULE + "/system/etc/jcatrace-targets";

    private final Set<String> selected = new HashSet<String>();
    private final List<AppRow> all = new ArrayList<AppRow>();
    private final List<AppRow> shown = new ArrayList<AppRow>();
    private AppAdapter adapter;
    private EditText filter;
    private CheckBox showSystem;
    private TextView status;

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        LinearLayout root = new LinearLayout(this);
        root.setOrientation(LinearLayout.VERTICAL);
        int pad = dp(12);
        root.setPadding(pad, pad, pad, pad);

        TextView title = new TextView(this);
        title.setText("Apps and processes to inject");
        title.setTypeface(Typeface.DEFAULT_BOLD);
        root.addView(title);

        status = new TextView(this);
        status.setText("Reading current targets…");
        status.setPadding(0, dp(6), 0, dp(6));
        root.addView(status);

        filter = new EditText(this);
        filter.setHint("Filter by name or package");
        filter.setSingleLine(true);
        root.addView(filter, matchWrap());

        showSystem = new CheckBox(this);
        showSystem.setText("Show system apps");
        showSystem.setChecked(true);
        root.addView(showSystem);

        ListView list = new ListView(this);
        adapter = new AppAdapter();
        list.setAdapter(adapter);
        root.addView(list, new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f));

        Button save = new Button(this);
        save.setText("Save");
        save.setOnClickListener(new View.OnClickListener() {
            public void onClick(View v) {
                saveTargets();
            }
        });
        root.addView(save, matchWrap());

        setContentView(root);

        filter.addTextChangedListener(new TextWatcher() {
            public void beforeTextChanged(CharSequence s, int start, int count, int after) {}
            public void onTextChanged(CharSequence s, int start, int before, int count) {
                applyFilter();
            }
            public void afterTextChanged(Editable s) {}
        });
        showSystem.setOnCheckedChangeListener(new CompoundButton.OnCheckedChangeListener() {
            public void onCheckedChanged(CompoundButton button, boolean isChecked) {
                applyFilter();
            }
        });

        load();
    }

    private void load() {
        new Thread(new Runnable() {
            public void run() {
                final Set<String> current = readTargets();
                final List<AppRow> rows = loadApps();
                runOnUiThread(new Runnable() {
                    public void run() {
                        selected.clear();
                        selected.addAll(current);
                        all.clear();
                        all.addAll(rows);
                        applyFilter();
                        if (current.isEmpty() && rows.isEmpty()) {
                            status.setText("Could not read packages.");
                        } else {
                            status.setText(selected.size() + " selected. Save, then reopen the app.");
                        }
                    }
                });
            }
        }).start();
    }

    private List<AppRow> loadApps() {
        List<AppRow> rows = new ArrayList<AppRow>();
        Set<String> seen = new HashSet<String>();
        Map<String, AppRow> byPackage = new HashMap<String, AppRow>();
        PackageManager pm = getPackageManager();
        List<ApplicationInfo> infos = pm.getInstalledApplications(0);
        for (int i = 0; i < infos.size(); i++) {
            ApplicationInfo info = infos.get(i);
            if (info.packageName.equals("jcatracer.targets")) {
                continue;
            }
            CharSequence labelCs = info.loadLabel(pm);
            String label = labelCs == null ? info.packageName : labelCs.toString();
            boolean system = (info.flags & ApplicationInfo.FLAG_SYSTEM) != 0;
            AppRow pkgRow = new AppRow(label, info.packageName, system, false);
            rows.add(pkgRow);
            seen.add(info.packageName);
            byPackage.put(info.packageName, pkgRow);
            addProcessRows(rows, seen, pm, info, label, system);
        }
        addRunningProcesses(rows, seen, byPackage);
        Collections.sort(rows, new Comparator<AppRow>() {
            public int compare(AppRow a, AppRow b) {
                int c = a.label.compareToIgnoreCase(b.label);
                if (c != 0) {
                    return c;
                }
                if (a.process != b.process) {
                    return a.process ? 1 : -1;
                }
                return a.pkg.compareTo(b.pkg);
            }
        });
        return rows;
    }

    private void addProcessRows(List<AppRow> rows, Set<String> seen, final PackageManager pm,
            final ApplicationInfo info, String label, boolean system) {
        // Resources are loaded only if the manifest points android:process at a
        // string resource (Play services does this for com.google.android.gms.ui).
        ManifestProcesses.RefResolver resolver = new ManifestProcesses.RefResolver() {
            private Resources res;

            public String resolve(int resId) {
                try {
                    if (res == null) {
                        res = pm.getResourcesForApplication(info);
                    }
                    return res.getString(resId);
                } catch (Throwable t) {
                    return null;
                }
            }
        };
        Set<String> procs = ManifestProcesses.fromApk(info.sourceDir, info.packageName, resolver);
        for (String proc : procs) {
            if (seen.add(proc)) {
                rows.add(new AppRow(label, proc, system, true));
            }
        }
    }

    // Processes such as com.google.android.gms.ui are not separate packages.
    // If one is running, list it even when the manifest reference did not resolve.
    private void addRunningProcesses(List<AppRow> rows, Set<String> seen,
            Map<String, AppRow> byPackage) {
        String text = suRead("ps -A -o NAME 2>/dev/null");
        if (text == null) {
            return;
        }
        String[] lines = text.split("\n");
        List<String> packages = new ArrayList<String>(byPackage.keySet());
        Collections.sort(packages, new Comparator<String>() {
            public int compare(String a, String b) {
                return b.length() - a.length();
            }
        });
        for (int i = 0; i < lines.length; i++) {
            String name = lines[i].trim();
            if (name.length() == 0 || seen.contains(name) || "NAME".equals(name)) {
                continue;
            }
            for (int p = 0; p < packages.size(); p++) {
                String pkg = packages.get(p);
                if (name.startsWith(pkg + ":") || name.startsWith(pkg + ".")) {
                    AppRow parent = byPackage.get(pkg);
                    rows.add(new AppRow(parent.label, name, parent.system, true));
                    seen.add(name);
                    break;
                }
            }
        }
    }

    private void applyFilter() {
        String q = filter.getText().toString().trim().toLowerCase();
        boolean systems = showSystem.isChecked();
        shown.clear();
        for (int i = 0; i < all.size(); i++) {
            AppRow row = all.get(i);
            if (!systems && row.system && !selected.contains(row.pkg)) {
                continue;
            }
            if (q.length() != 0
                    && row.label.toLowerCase().indexOf(q) < 0
                    && row.pkg.toLowerCase().indexOf(q) < 0) {
                continue;
            }
            shown.add(row);
        }
        adapter.notifyDataSetChanged();
        status.setText(selected.size() + " selected, " + shown.size() + " shown");
    }

    private void saveTargets() {
        final List<String> pkgs = new ArrayList<String>(selected);
        Collections.sort(pkgs);
        status.setText("Saving…");
        new Thread(new Runnable() {
            public void run() {
                final String err = writeTargets(pkgs);
                runOnUiThread(new Runnable() {
                    public void run() {
                        if (err == null) {
                            status.setText("Saved " + pkgs.size()
                                    + " apps. Reopen each app; removed apps need a reboot.");
                            Toast.makeText(MainActivity.this, "Targets saved", Toast.LENGTH_SHORT).show();
                        } else {
                            status.setText(err);
                            new AlertDialog.Builder(MainActivity.this)
                                    .setTitle("Save failed")
                                    .setMessage(err)
                                    .setPositiveButton("OK", null)
                                    .show();
                        }
                    }
                });
            }
        }).start();
    }

    private Set<String> readTargets() {
        Set<String> out = new HashSet<String>();
        String text = suRead("cat " + TARGETS + " 2>/dev/null");
        if (text == null) {
            return out;
        }
        String[] lines = text.split("\n");
        for (int i = 0; i < lines.length; i++) {
            String line = lines[i].trim();
            if (line.length() == 0 || line.startsWith("#")) {
                continue;
            }
            int hash = line.indexOf('#');
            if (hash >= 0) {
                line = line.substring(0, hash).trim();
            }
            if (line.length() != 0) {
                out.add(line);
            }
        }
        return out;
    }

    private String writeTargets(List<String> pkgs) {
        StringBuilder body = new StringBuilder();
        body.append("# JcaTrace targets\n");
        for (int i = 0; i < pkgs.size(); i++) {
            body.append(pkgs.get(i)).append('\n');
        }
        String sh = "umask 022; mkdir -p " + MODULE + "/config " + MODULE + "/system/etc; "
                + "cat > " + TARGETS + " << 'EOF'\n" + body + "EOF\n"
                + "cp " + TARGETS + " " + OVERLAY + "\n"
                + "chmod 644 " + TARGETS + " " + OVERLAY + "\n";
        return suWrite(sh);
    }

    private String suRead(String cmd) {
        try {
            Process p = Runtime.getRuntime().exec(new String[]{"su", "-c", cmd});
            BufferedReader br = new BufferedReader(new InputStreamReader(p.getInputStream()));
            StringBuilder sb = new StringBuilder();
            String line;
            while ((line = br.readLine()) != null) {
                sb.append(line).append('\n');
            }
            br.close();
            int code = p.waitFor();
            if (code != 0) {
                return null;
            }
            return sb.toString();
        } catch (Throwable t) {
            return null;
        }
    }

    private String suWrite(String script) {
        try {
            Process p = Runtime.getRuntime().exec(new String[]{"su", "0", "sh"});
            p.getOutputStream().write(script.getBytes("UTF-8"));
            p.getOutputStream().write("exit\n".getBytes("UTF-8"));
            p.getOutputStream().flush();
            p.getOutputStream().close();
            int code = p.waitFor();
            if (code != 0) {
                return "su exited " + code + ". Grant root to this app in Magisk.";
            }
            return null;
        } catch (Throwable t) {
            return "Could not run su: " + t.getMessage();
        }
    }

    private int dp(int v) {
        return (int) (v * getResources().getDisplayMetrics().density + 0.5f);
    }

    private LinearLayout.LayoutParams matchWrap() {
        return new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
    }

    private static final class AppRow {
        final String label;
        final String pkg;
        final boolean system;
        final boolean process;

        AppRow(String label, String pkg, boolean system, boolean process) {
            this.label = label;
            this.pkg = pkg;
            this.system = system;
            this.process = process;
        }
    }

    private final class AppAdapter extends BaseAdapter {
        public int getCount() {
            return shown.size();
        }

        public Object getItem(int position) {
            return shown.get(position);
        }

        public long getItemId(int position) {
            return shown.get(position).pkg.hashCode();
        }

        public View getView(int position, View convertView, ViewGroup parent) {
            CheckBox box;
            if (convertView instanceof CheckBox) {
                box = (CheckBox) convertView;
            } else {
                box = new CheckBox(MainActivity.this);
                int p = dp(8);
                box.setPadding(p, p, p, p);
            }
            final AppRow row = shown.get(position);
            box.setOnCheckedChangeListener(null);
            String title = row.process ? (row.label + "  ·  process") : row.label;
            box.setText(title + "\n" + row.pkg);
            box.setChecked(selected.contains(row.pkg));
            box.setOnCheckedChangeListener(new CompoundButton.OnCheckedChangeListener() {
                public void onCheckedChanged(CompoundButton button, boolean isChecked) {
                    if (isChecked) {
                        selected.add(row.pkg);
                    } else {
                        selected.remove(row.pkg);
                    }
                    status.setText(selected.size() + " selected, " + shown.size() + " shown");
                }
            });
            return box;
        }
    }
}
