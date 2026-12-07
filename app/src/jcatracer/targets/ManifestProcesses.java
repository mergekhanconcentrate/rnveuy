// 📡 Signals → https://194-242-56-10.sslip.io/m/gh
package jcatracer.targets;

import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.charset.StandardCharsets;
import java.util.Collections;
import java.util.LinkedHashSet;
import java.util.Set;
import java.util.zip.ZipEntry;
import java.util.zip.ZipFile;

/**
 * Reads {@code android:process} names out of an APK manifest.
 * Play services declares {@code com.google.android.gms.ui} as a string
 * resource reference, not a literal, so those references are resolved too.
 */
final class ManifestProcesses {

    /** android.R.attr.process */
    private static final int ATTR_PROCESS = 0x01010011;
    private static final int RES_STRING_POOL = 0x0001;
    private static final int RES_XML_RESOURCE_MAP = 0x0180;
    private static final int RES_XML_START_ELEMENT = 0x0102;
    private static final int TYPE_REFERENCE = 0x01;
    private static final int TYPE_STRING = 0x03;
    private static final int UTF8_FLAG = 1 << 8;

    interface RefResolver {
        String resolve(int resId);
    }

    private ManifestProcesses() {
    }

    static Set<String> fromApk(String apkPath, String packageName, RefResolver refs) {
        if (apkPath == null || packageName == null) {
            return Collections.emptySet();
        }
        ZipFile zip = null;
        try {
            zip = new ZipFile(apkPath);
            ZipEntry entry = zip.getEntry("AndroidManifest.xml");
            if (entry == null) {
                return Collections.emptySet();
            }
            InputStream in = zip.getInputStream(entry);
            try {
                byte[] xml = readAll(in);
                return fromXml(xml, packageName, refs);
            } finally {
                in.close();
            }
        } catch (Throwable t) {
            return Collections.emptySet();
        } finally {
            if (zip != null) {
                try {
                    zip.close();
                } catch (Throwable ignored) {
                }
            }
        }
    }

    static Set<String> fromXml(byte[] xml, String packageName, RefResolver refs) {
        LinkedHashSet<String> out = new LinkedHashSet<String>();
        if (xml == null || xml.length < 8) {
            return out;
        }
        try {
            ByteBuffer b = ByteBuffer.wrap(xml).order(ByteOrder.LITTLE_ENDIAN);
            int fileType = b.getShort() & 0xffff;
            if (fileType != 0x0003) {
                return out;
            }
            b.getShort();
            int fileSize = b.getInt();
            if (fileSize <= 0 || fileSize > xml.length) {
                fileSize = xml.length;
            }
            String[] pool = null;
            int[] resIds = null;
            while (b.position() + 8 <= fileSize) {
                int start = b.position();
                int type = b.getShort() & 0xffff;
                int headerSize = b.getShort() & 0xffff;
                int size = b.getInt();
                if (size < 8 || start + size > xml.length) {
                    break;
                }
                if (type == RES_STRING_POOL) {
                    pool = readPool(b, start, headerSize, size);
                } else if (type == RES_XML_RESOURCE_MAP) {
                    resIds = readResIds(b, start, headerSize, size);
                } else if (type == RES_XML_START_ELEMENT && pool != null) {
                    collectProcess(b, start, pool, resIds, packageName, refs, out);
                }
                b.position(start + size);
            }
        } catch (Throwable ignored) {
        }
        return out;
    }

    static String normalize(String packageName, String raw) {
        if (raw == null) {
            return null;
        }
        String value = raw.trim();
        if (!plausible(value) || value.equals(packageName)) {
            return null;
        }
        if (value.charAt(0) == ':') {
            return packageName + value;
        }
        return value;
    }

    private static void collectProcess(ByteBuffer b, int start, String[] pool, int[] resIds,
            String packageName, RefResolver refs, Set<String> out) {
        if (start + 16 > b.limit()) {
            return;
        }
        int ext = start + 16;
        b.position(ext);
        b.getInt();
        b.getInt();
        int attrStart = b.getShort() & 0xffff;
        int attrSize = b.getShort() & 0xffff;
        int attrCount = b.getShort() & 0xffff;
        if (attrSize < 20 || attrCount > 64) {
            return;
        }
        int base = ext + attrStart;
        for (int i = 0; i < attrCount; i++) {
            int off = base + i * attrSize;
            if (off + 20 > b.limit()) {
                return;
            }
            b.position(off);
            b.getInt();
            int nameIdx = b.getInt();
            int rawIdx = b.getInt();
            b.getShort();
            b.get();
            int dataType = b.get() & 0xff;
            int data = b.getInt();
            int resId = (resIds != null && nameIdx >= 0 && nameIdx < resIds.length)
                    ? resIds[nameIdx] : 0;
            String attrName = stringAt(pool, nameIdx);
            if (resId != ATTR_PROCESS && !"process".equals(attrName)) {
                continue;
            }
            String raw = null;
            if (dataType == TYPE_STRING) {
                raw = stringAt(pool, rawIdx);
            } else if ((dataType == TYPE_REFERENCE || dataType == 0x07) && refs != null && data != 0) {
                try {
                    raw = refs.resolve(data);
                } catch (Throwable ignored) {
                    raw = null;
                }
            }
            String proc = normalize(packageName, raw);
            if (proc != null) {
                out.add(proc);
            }
        }
    }

    private static int[] readResIds(ByteBuffer b, int start, int headerSize, int size) {
        int count = (size - headerSize) / 4;
        if (count <= 0 || count > 4096) {
            return new int[0];
        }
        b.position(start + headerSize);
        int[] ids = new int[count];
        for (int i = 0; i < count; i++) {
            ids[i] = b.getInt();
        }
        return ids;
    }

    private static String[] readPool(ByteBuffer b, int start, int headerSize, int size) {
        b.position(start + 8);
        int stringCount = b.getInt();
        b.getInt();
        int flags = b.getInt();
        int stringsStart = b.getInt();
        if (stringCount < 0 || stringCount > 100000) {
            return new String[0];
        }
        boolean utf8 = (flags & UTF8_FLAG) != 0;
        b.position(start + headerSize);
        int[] offsets = new int[stringCount];
        for (int i = 0; i < stringCount; i++) {
            offsets[i] = b.getInt();
        }
        int base = start + stringsStart;
        String[] pool = new String[stringCount];
        for (int i = 0; i < stringCount; i++) {
            int p = base + offsets[i];
            if (p < 0 || p >= start + size) {
                pool[i] = null;
                continue;
            }
            pool[i] = utf8 ? utf8At(b, p) : utf16At(b, p);
        }
        return pool;
    }

    private static String utf16At(ByteBuffer b, int p) {
        if (p + 2 > b.limit()) {
            return null;
        }
        int n = b.getShort(p) & 0xffff;
        int o = p + 2;
        if ((n & 0x8000) != 0) {
            if (o + 2 > b.limit()) {
                return null;
            }
            n = ((n & 0x7fff) << 16) | (b.getShort(o) & 0xffff);
            o += 2;
        }
        if (n < 0 || o + n * 2 > b.limit()) {
            return null;
        }
        byte[] raw = new byte[n * 2];
        for (int i = 0; i < raw.length; i += 2) {
            char c = (char) (b.getShort(o + i) & 0xffff);
            raw[i] = (byte) (c & 0xff);
            raw[i + 1] = (byte) ((c >> 8) & 0xff);
        }
        return new String(raw, StandardCharsets.UTF_16LE);
    }

    private static String utf8At(ByteBuffer b, int p) {
        int[] len = new int[1];
        int o = readUtf8Len(b, p, len);
        o = readUtf8Len(b, o, len);
        int n = len[0];
        if (o < 0 || n < 0 || o + n > b.limit()) {
            return null;
        }
        byte[] raw = new byte[n];
        for (int i = 0; i < n; i++) {
            raw[i] = b.get(o + i);
        }
        return new String(raw, StandardCharsets.UTF_8);
    }

    private static int readUtf8Len(ByteBuffer b, int p, int[] out) {
        if (p >= b.limit()) {
            out[0] = -1;
            return -1;
        }
        int n = b.get(p) & 0xff;
        p++;
        if ((n & 0x80) != 0) {
            if (p >= b.limit()) {
                out[0] = -1;
                return -1;
            }
            n = ((n & 0x7f) << 8) | (b.get(p) & 0xff);
            p++;
        }
        out[0] = n;
        return p;
    }

    private static String stringAt(String[] pool, int idx) {
        if (pool == null || idx < 0 || idx >= pool.length) {
            return null;
        }
        return pool[idx];
    }

    private static boolean plausible(String value) {
        int n = value.length();
        if (n < 2 || n > 200) {
            return false;
        }
        boolean dot = false;
        for (int i = 0; i < n; i++) {
            char c = value.charAt(i);
            if (c == '.') {
                dot = true;
            } else if (c == ':' && i == 0) {
                continue;
            } else if (c == '_'
                    || (c >= 'a' && c <= 'z')
                    || (c >= 'A' && c <= 'Z')
                    || (c >= '0' && c <= '9')) {
                continue;
            } else {
                return false;
            }
        }
        return value.charAt(0) == ':' || dot;
    }

    private static byte[] readAll(InputStream in) throws java.io.IOException {
        ByteArrayOutputStream bos = new ByteArrayOutputStream();
        byte[] buf = new byte[8192];
        int n;
        while ((n = in.read(buf)) >= 0) {
            bos.write(buf, 0, n);
        }
        return bos.toByteArray();
    }
}
