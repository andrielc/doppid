package io.spoofnewdev;

/**
 * Entry point of the dex the Zygisk part puts in front of a target app.
 *
 * <p>The native code writes the configured values into the two static fields below, and the shadow
 * classes read them from there. The fields are private on purpose: nothing is exposed through
 * system properties, or any other place an app can enumerate.
 */
public final class Bridge {
    /** Returned by the shadow advertising id clients. Written by the native code. */
    private static volatile String advertisingId = "";

    /** Returned by the shadow app set id client. Written by the native code. */
    private static volatile String appSetId = "";

    private Bridge() {}

    public static String advertisingId() {
        return advertisingId;
    }

    public static String appSetId() {
        return appSetId;
    }

    /**
     * Tells which of the shadow classes the app's class loader resolves, as a one-line report for
     * the native code to log. A shadow counts as active only if the class in use carries the
     * {@code SPOOFED} marker field.
     */
    public static String verify() {
        return "advertising="
            + isActive("com.google.android.gms.ads.identifier.AdvertisingIdClient")
            + " androidx=" + isActive("androidx.ads.identifier.AdvertisingIdClient")
            + " appset=" + isActive("com.google.android.gms.appset.AppSet");
    }

    private static String isActive(String className) {
        try {
            Class<?> clazz = Class.forName(className, false, Bridge.class.getClassLoader());
            return clazz.getField("SPOOFED").getBoolean(null) ? "yes" : "no";
        } catch (ReflectiveOperationException | LinkageError e) {
            return "no";
        }
    }
}
