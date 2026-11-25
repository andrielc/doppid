package com.google.android.gms.ads.identifier;

import android.content.Context;

/** Stand-in for the app's own client. Returns a fixed "original" id. */
public final class AdvertisingIdClient {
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

    public static Info getAdvertisingIdInfo(Context context) {
        return new Info("original-gms-advertising-id", true);
    }
}
