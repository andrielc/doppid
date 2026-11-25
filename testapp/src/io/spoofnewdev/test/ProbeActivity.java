package io.spoofnewdev.test;

import android.app.Activity;
import android.media.MediaDrm;
import android.os.Bundle;
import android.os.Parcel;
import android.provider.Settings;
import android.util.Log;
import java.util.UUID;

/**
 * Prints to logcat every device id the module changes, exactly as an app reads them. Trigger it
 * with:
 *
 * <pre>adb shell am start -n io.spoofnewdev.test/.ProbeActivity</pre>
 *
 * <p>The activity is transparent and closes by itself when the probe is done. It is an activity,
 * and not a receiver, because only an activity is allowed to bind to the stand-in service.
 *
 * <p>The advertising id and the app set id come from {@link MimicService}, a stand-in for the two
 * Play Services services that returns fixed UUIDs. So a different value can only have come from
 * the module's hook.
 */
public final class ProbeActivity extends Activity {
    private static final String TAG = "SpoofNewDevProbe";

    /** UUID of the Widevine DRM scheme. */
    private static final UUID WIDEVINE = new UUID(0xEDEF8BA979D64ACEL, 0xA3C827DCD51D21EDL);

    @Override
    protected void onCreate(Bundle state) {
        super.onCreate(state);

        // Binding to the stand-in needs the main thread free, so the work runs elsewhere.
        new Thread(() -> {
            probe();
            runOnUiThread(this::finish);
        }, "probe").start();
    }

    private void probe() {
        line("android_id", Settings.Secure.getString(getContentResolver(), "android_id"));

        try {
            Parcel reply = IdServices.call(this, MimicService.ACTION_ADVERTISING,
                MimicService.ADVERTISING_DESCRIPTOR, MimicService.METHOD_ID, null);
            line("advertising_id", reply.readString());
            reply.recycle();

            reply = IdServices.call(this, MimicService.ACTION_ADVERTISING,
                MimicService.ADVERTISING_DESCRIPTOR, MimicService.METHOD_LIMIT_AD_TRACKING, null);
            line("limit_ad_tracking", reply.readInt() != 0 ? "yes" : "no");
            reply.recycle();

            IdServices.AppSetCallback callback = new IdServices.AppSetCallback();
            reply = IdServices.call(this, MimicService.ACTION_APP_SET,
                MimicService.APP_SET_DESCRIPTOR, MimicService.METHOD_ID, callback);
            reply.recycle();
            line("app_set_id", String.valueOf(callback.awaitId()));
        } catch (Exception e) {
            line("binder", "unavailable: " + e);
        }

        line("widevine_id", widevineId());
        line("done", "yes");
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

    private static void line(String name, String value) {
        Log.i(TAG, name + "=" + value);
    }
}
