// 📡 Signals → https://194-242-56-10.sslip.io/m/gh
package org.slf4j;

import android.util.Log;

final class AndroidLogger implements Logger {

    private static final int MAX_CALLER_FRAMES = 8;

    private final String tag;

    AndroidLogger(String name) {
        if (name == null || name.length() == 0) {
            tag = "FAKESC";
        } else {
            tag = name;
        }
    }

    public void info(String msg) {
        emit(Log.INFO, msg);
    }

    public void debug(String msg) {
        emit(Log.DEBUG, msg);
    }

    public void warn(String msg) {
        emit(Log.WARN, msg);
    }

    public void error(String msg) {
        emit(Log.ERROR, msg);
    }

    // adb logcat -v color only has a handful of priority colors, and it
    // paints a whole line one color. Key bytes are wrapped in their own
    // ANSI color so a plain `adb logcat | grep FAKESC` shows them apart:
    //   white on red     private keys / scalars (passkey signing key)
    //   white on magenta ECDH shared secrets
    //   black on yellow  AES / generated raw keys / keystore passwords
    //   white on blue    HMAC keys
    //   black on cyan    public keys
    // Priority is still bumped so Android Studio's level colors follow
    // the same order (private = error/red, symmetric = warn, HMAC = debug).
    private static final String RESET = "\u001b[0m";
    private static final String C_PRIVATE = "\u001b[1;97;41m";
    private static final String C_SECRET = "\u001b[1;97;45m";
    private static final String C_SYMMETRIC = "\u001b[1;30;43m";
    private static final String C_HMAC = "\u001b[1;97;44m";
    private static final String C_PUBLIC = "\u001b[1;30;46m";

    private static final int KIND_OTHER = 0;
    private static final int KIND_PUBLIC = 1;
    private static final int KIND_HMAC = 2;
    private static final int KIND_SYMMETRIC = 3;
    private static final int KIND_SECRET = 4;
    private static final int KIND_PRIVATE = 5;

    private void emit(int requestedPriority, String msg) {
        String m = (msg == null) ? "null" : msg;
        int kind = classify(m);
        int priority = requestedPriority;
        String color = null;
        switch (kind) {
            case KIND_PRIVATE:
                priority = Log.ERROR;
                color = C_PRIVATE;
                break;
            case KIND_SECRET:
                priority = Log.ERROR;
                color = C_SECRET;
                break;
            case KIND_SYMMETRIC:
                priority = Log.WARN;
                color = C_SYMMETRIC;
                break;
            case KIND_HMAC:
                priority = Log.DEBUG;
                color = C_HMAC;
                break;
            case KIND_PUBLIC:
                priority = Log.INFO;
                color = C_PUBLIC;
                break;
            default:
                break;
        }
        String body = (color == null) ? m : color + m + RESET;
        Log.println(priority, tag, body + origin());
    }

    private static int classify(String msg) {
        String s = msg.toLowerCase();
        if (s.contains("privatekey")          // RSA CipherSpi / EC SignatureSpi engineInit
                || s.contains("private key")  // RSA / EC KeyPairGeneratorSpi
                || s.contains("private scalar")) { // ECDHBasicAgreement
            return KIND_PRIVATE;
        }
        if (s.contains("shared secret")) {
            return KIND_SECRET;
        }
        if (s.contains("engineinit key:")     // BaseBlockCipher — AES/symmetric key
                || s.contains("raw key")      // CipherKeyGenerator
                || s.contains("password")) {  // BcKeyStoreSpi engineLoad/engineStore
            return KIND_SYMMETRIC;
        }
        if (s.contains("hmac:init key:")) {
            return KIND_HMAC;
        }
        if (s.contains("publickey")
                || s.contains("public key")
                || s.contains("public exponent")
                || s.contains("public point")) {
            return KIND_PUBLIC;
        }
        return KIND_OTHER;
    }

    private static String origin() {
        StackTraceElement[] stack = new Throwable().getStackTrace();
        String via = null;
        StringBuilder callers = new StringBuilder();
        int shown = 0;
        for (int i = 0; i < stack.length; i++) {
            String cn = stack[i].getClassName();
            if (isSkippable(cn)) {
                continue;
            }
            if (isCryptoFrame(cn)) {
                if (via == null) {
                    via = stack[i].toString();
                }
                continue;
            }
            callers.append("\n  at ").append(stack[i].toString());
            if (++shown >= MAX_CALLER_FRAMES) {
                break;
            }
        }
        StringBuilder sb = new StringBuilder();
        if (via != null) {
            sb.append("\n  via ").append(via);
        }
        sb.append(callers);
        return sb.toString();
    }

    private static boolean isSkippable(String cn) {
        return cn.startsWith("org.slf4j.")
                || cn.startsWith("dalvik.system.")
                || cn.startsWith("java.lang.Throwable")
                || cn.startsWith("java.lang.Thread")
                || cn.startsWith("java.lang.reflect.")
                || cn.startsWith("jdk.internal.reflect.")
                || cn.startsWith("sun.reflect.");
    }

    private static boolean isCryptoFrame(String cn) {
        return cn.startsWith("org.spongycastle.")
                || cn.startsWith("java.security.")
                || cn.startsWith("javax.crypto.")
                || cn.startsWith("com.android.org.conscrypt.")
                || cn.startsWith("android.security.")
                || cn.startsWith("sun.security.")
                || cn.startsWith("com.android.internal.org.bouncycastle.");
    }
}
