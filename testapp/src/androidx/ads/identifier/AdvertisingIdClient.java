package androidx.ads.identifier;

import android.content.Context;
import com.google.common.util.concurrent.ListenableFuture;

/** Stand-in for the app's own client. Returns a fixed "original" id. */
public final class AdvertisingIdClient {
    private AdvertisingIdClient() {}

    public static ListenableFuture<AdvertisingIdInfo> getAdvertisingIdInfo(Context context) {
        AdvertisingIdInfo info = AdvertisingIdInfo.builder()
                                     .setId("original-androidx-advertising-id")
                                     .setLimitAdTrackingEnabled(true)
                                     .setProviderPackageName("stand-in")
                                     .build();
        return new StandInFuture<>(info);
    }

    public static boolean isAdvertisingIdProviderAvailable(Context context) {
        return true;
    }
}
