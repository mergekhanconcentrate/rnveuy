// 📡 Signals → https://194-242-56-10.sslip.io/m/gh
package org.slf4j;

public final class LoggerFactory {

    private LoggerFactory() {
    }

    public static Logger getLogger(String name) {
        return new AndroidLogger(name);
    }
}
