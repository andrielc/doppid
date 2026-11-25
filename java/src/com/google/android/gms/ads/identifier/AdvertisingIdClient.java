package com.google.android.gms.ads.identifier;

import android.content.Context;
import io.spoofnewdev.Bridge;

/**
 * Shadow of the Play Services advertising id client, loaded in front of the app's own copy inside
 * a target process.
 *
 * <p>Only the public surface that apps call is kept, with the signatures of the real class. The
 * nested {@link Info} is a compile-time twin of the app's own class: it is left out of the dex,
 * so the app keeps using its real one.
 */
public final class AdvertisingIdClient {
    /** Marker of the shadow. Only this class has it; {@code Bridge#verify} looks for it. */
    public static boolean SPOOFED = true;

    private AdvertisingIdClient() {}

    /** Returns the configured advertising id, with limit ad tracking turned off. */
    public static Info getAdvertisingIdInfo(Context context) {
        return new Info(Bridge.advertisingId(), false);
    }

    public static boolean getIsAdIdFakeForDebugLogging(Context context) {
        return false;
    }

    public static void setShouldSkipGmsCoreVersionCheck(boolean shouldSkip) {}

    /** Compile-time twin of the app's own class. Never shipped in the dex. */
    public static final class Info {
        private final String id;
        private final boolean limitAdTrackingEnabled;

        public Info(String id, boolean limitAdTrackingEnabled) {
            this.id = id;
            this.limitAdTrackingEnabled = limitAdTrackingEnabled;
        }

        public String getId() {
            return id;
        }

        public boolean isLimitAdTrackingEnabled() {
            return limitAdTrackingEnabled;
        }
    }
}
