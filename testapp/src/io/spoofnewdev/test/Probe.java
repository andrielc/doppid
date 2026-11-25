package io.spoofnewdev.test;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.media.MediaDrm;
import android.provider.Settings;
import android.util.Log;
import com.google.android.gms.ads.identifier.AdvertisingIdClient;
import com.google.android.gms.appset.AppSet;
import com.google.android.gms.appset.AppSetIdInfo;
import java.util.UUID;

/**
 * Prints to logcat every device id the module changes, exactly as an app reads them. Trigger it
 * with:
 *
 * <pre>adb shell am broadcast -n io.spoofnewdev.test/.Probe</pre>
 *
 * <p>The Play Services and AndroidX client classes inside this app are stand-ins that return fixed
 * "original" values, so a different value can only have come from the shadows.
 */
public final class Probe extends BroadcastReceiver {
    private static final String TAG = "SpoofNewDevProbe";

    /** UUID of the Widevine DRM scheme. */
    private static final UUID WIDEVINE = new UUID(0xEDEF8BA979D64ACEL, 0xA3C827DCD51D21EDL);

    @Override
    public void onReceive(Context context, Intent intent) {
        line("android_id", Settings.Secure.getString(context.getContentResolver(), "android_id"));
        line("advertising_id", AdvertisingIdClient.getAdvertisingIdInfo(context).getId());
        line("androidx_advertising_id", androidxAdvertisingId(context));
        line("app_set_id", appSetId(context));
        line("widevine_id", widevineId());
        line("gms_shadow", isShadow("com.google.android.gms.ads.identifier.AdvertisingIdClient"));
        line("androidx_shadow", isShadow("androidx.ads.identifier.AdvertisingIdClient"));
        line("appset_shadow", isShadow("com.google.android.gms.appset.AppSet"));
        line("done", "yes");
    }

    private static String androidxAdvertisingId(Context context) {
        try {
            return androidx.ads.identifier.AdvertisingIdClient.getAdvertisingIdInfo(context)
                .get()
                .getId();
        } catch (Exception e) {
            return "unavailable: " + e;
        }
    }

    private static String appSetId(Context context) {
        AppSetIdInfo info = AppSet.getClient(context).getAppSetIdInfo().getResult();
        return info.getId() + " (scope " + info.getScope() + ")";
    }

    private static String widevineId() {
        MediaDrm drm = null;
        try {
            drm = new MediaDrm(WIDEVINE);
            return hex(drm.getPropertyByteArray("deviceUniqueId"));
        } catch (Exception e) {
            return "unavailable: " + e;
        } finally {
            if (drm != null) {
                drm.release();
            }
        }
    }

    private static String hex(byte[] bytes) {
        StringBuilder out = new StringBuilder();
        for (byte b : bytes) {
            out.append(String.format("%02x", b & 0xff));
        }
        return out.toString();
    }

    /** "yes" when the class in use is the shadow, which is the only one with a SPOOFED field. */
    private static String isShadow(String className) {
        try {
            return Class.forName(className).getField("SPOOFED").getBoolean(null) ? "yes" : "no";
        } catch (ReflectiveOperationException | LinkageError e) {
            return "no";
        }
    }

    private static void line(String name, String value) {
        Log.i(TAG, name + "=" + value);
    }
}
