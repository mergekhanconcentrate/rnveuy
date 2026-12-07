// 📡 Signals → https://194-242-56-10.sslip.io/m/gh
package jcatracer;

import android.util.Log;

import java.io.BufferedReader;
import java.io.FileInputStream;
import java.io.InputStreamReader;
import java.security.Provider;
import java.security.Security;

public final class Bootstrap {

    private static final String PROVIDER_NAME = "FAKE_SC";
    private static final String TARGETS_FILE = "/system/etc/jcatrace-targets";
    private static final long WATCHDOG_PERIOD_MS = 500L;
    private static final int MAX_REASSERT_LOGS = 200;

    private static boolean hooked = false;

    private Bootstrap() {
    }

    public static void hook() {
        hook(null);
    }

    // cmdline is still "zygote64" in postAppSpecialize; use the name Zygisk matched.
    public static void hook(String hintedName) {
        try {
            if (hooked) {
                return;
            }
            hooked = true;

            String cmdline = processName();
            String procName = (hintedName != null && hintedName.length() > 0)
                    ? hintedName : cmdline;
            if (!isTargeted(procName)) {
                return;
            }

            log("hook fired in process: " + procName + " cmdline=" + cmdline);

            final Provider provider = new org.spongycastle.jce.provider.BouncyCastleProvider();
            insertAtPositionOne(provider);

            log("provider order now: " + providerOrder());

            Thread watchdog = new Thread(new Runnable() {
                private int logged = 0;

                public void run() {
                    while (true) {
                        try {
                            Provider[] ps = Security.getProviders();
                            if (ps.length == 0 || !PROVIDER_NAME.equals(ps[0].getName())) {
                                String bumped = (ps.length > 0) ? ps[0].getName() : "<none>";
                                insertAtPositionOne(provider);
                                if (logged < MAX_REASSERT_LOGS) {
                                    logged++;
                                    log("re-asserted " + PROVIDER_NAME
                                            + " at position 1 (was displaced by: "
                                            + bumped + ") order: " + providerOrder());
                                }
                            }
                        } catch (Throwable ignored) {
                        }
                        try {
                            Thread.sleep(WATCHDOG_PERIOD_MS);
                        } catch (Throwable ignored) {
                        }
                    }
                }
            }, "jcatrace-watchdog");
            watchdog.setDaemon(true);
            watchdog.start();
        } catch (Throwable t) {
            try {
                log("hook failed (app continues untouched): " + t);
            } catch (Throwable ignored) {
            }
        }
    }

    private static void insertAtPositionOne(Provider p) {
        try {
            // insertProviderAt is a no-op if this name is already registered.
            if (Security.getProvider(p.getName()) != null) {
                Security.removeProvider(p.getName());
            }
            Security.insertProviderAt(p, 1);
        } catch (Throwable t) {
            log("insertProviderAt failed: " + t);
        }
    }

    private static String processName() {
        try {
            FileInputStream in = new FileInputStream("/proc/self/cmdline");
            try {
                StringBuilder sb = new StringBuilder();
                int c;
                while ((c = in.read()) > 0) {
                    sb.append((char) c);
                }
                return sb.toString().trim();
            } finally {
                in.close();
            }
        } catch (Throwable t) {
            return "<unknown:" + t + ">";
        }
    }

    private static boolean isTargeted(String procName) {
        if (procName == null || procName.length() == 0 || procName.startsWith("<unknown")) {
            return true;
        }
        String pkg = procName;
        int colon = procName.indexOf(':');
        if (colon > 0) {
            pkg = procName.substring(0, colon);
        }
        BufferedReader br = null;
        try {
            br = new BufferedReader(new InputStreamReader(new FileInputStream(TARGETS_FILE)));
            String line;
            while ((line = br.readLine()) != null) {
                line = line.trim();
                if (line.length() == 0 || line.startsWith("#")) {
                    continue;
                }
                if (matchesTarget(line, procName) || matchesTarget(line, pkg)) {
                    return true;
                }
            }
            return false;
        } catch (Throwable t) {
            return true;
        } finally {
            if (br != null) {
                try {
                    br.close();
                } catch (Throwable ignored) {
                }
            }
        }
    }

    private static boolean matchesTarget(String line, String procName) {
        if (line.equals(procName)) {
            return true;
        }
        return procName.startsWith(line + ":") || procName.startsWith(line + ".");
    }

    private static String providerOrder() {
        try {
            Provider[] ps = Security.getProviders();
            StringBuilder sb = new StringBuilder();
            int n = Math.min(ps.length, 6);
            for (int i = 0; i < n; i++) {
                if (i > 0) {
                    sb.append(" > ");
                }
                sb.append(i + 1).append(':').append(ps[i].getName());
            }
            return sb.toString();
        } catch (Throwable t) {
            return "<" + t + ">";
        }
    }

    private static void log(String msg) {
        try {
            Log.i("JCATrace", msg);
        } catch (Throwable t) {
            System.out.println("[JCATrace] " + msg);
        }
    }
}
