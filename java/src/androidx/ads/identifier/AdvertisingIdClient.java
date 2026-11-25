package androidx.ads.identifier;

import android.content.Context;
import com.google.common.util.concurrent.ListenableFuture;
import io.spoofnewdev.Bridge;
import io.spoofnewdev.CompletedFuture;

/**
 * Shadow of the AndroidX advertising id client, loaded in front of the app's own copy inside a
 * target process.
 *
 * <p>Only the two public static methods are kept, with the signatures of the real class. The
 * value is built through the app's own {@link AdvertisingIdInfo}, which is an interface there.
 */
public final class AdvertisingIdClient {
    /** Marker of the shadow. Only this class has it; {@code Bridge#verify} looks for it. */
    public static boolean SPOOFED = true;

    /** The provider of a real advertising id on Android is always Play Services. */
    private static final String PLAY_SERVICES = "com.google.android.gms";

    private AdvertisingIdClient() {}

    /** Returns the configured advertising id, already complete, with limit ad tracking off. */
    public static ListenableFuture<AdvertisingIdInfo> getAdvertisingIdInfo(Context context) {
        AdvertisingIdInfo info = AdvertisingIdInfo.builder()
                                     .setId(Bridge.advertisingId())
                                     .setLimitAdTrackingEnabled(false)
                                     .setProviderPackageName(PLAY_SERVICES)
                                     .build();
        return new CompletedFuture<>(info);
    }

    public static boolean isAdvertisingIdProviderAvailable(Context context) {
        return true;
    }
}
