package androidx.ads.identifier;

/** Stand-in for the app's own interface. */
public interface AdvertisingIdInfo {
    static Builder builder() {
        return new StandInBuilder();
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
