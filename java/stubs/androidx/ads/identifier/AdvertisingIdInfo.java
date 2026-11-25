package androidx.ads.identifier;

/** Compile-time twin of the app's own interface. Never shipped in the dex. */
public interface AdvertisingIdInfo {
    static Builder builder() {
        throw new UnsupportedOperationException("twin");
    }

    String getId();

    String getProviderPackageName();

    boolean isLimitAdTrackingEnabled();

    interface Builder {
        Builder setId(String id);

        Builder setLimitAdTrackingEnabled(boolean limitAdTrackingEnabled);

        Builder setProviderPackageName(String providerPackageName);

        AdvertisingIdInfo build();
    }
}
