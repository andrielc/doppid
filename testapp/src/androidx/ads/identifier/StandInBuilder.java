package androidx.ads.identifier;

/** Builder behind the stand-in {@link AdvertisingIdInfo}. */
final class StandInBuilder implements AdvertisingIdInfo.Builder {
    private String id;
    private boolean limitAdTrackingEnabled;
    private String providerPackageName;

    @Override
    public AdvertisingIdInfo.Builder setId(String id) {
        this.id = id;
        return this;
    }

    @Override
    public AdvertisingIdInfo.Builder setLimitAdTrackingEnabled(boolean limitAdTrackingEnabled) {
        this.limitAdTrackingEnabled = limitAdTrackingEnabled;
        return this;
    }

    @Override
    public AdvertisingIdInfo.Builder setProviderPackageName(String providerPackageName) {
        this.providerPackageName = providerPackageName;
        return this;
    }

    @Override
    public AdvertisingIdInfo build() {
        return new AdvertisingIdInfo() {
            @Override
            public String getId() {
                return id;
            }

            @Override
            public String getProviderPackageName() {
                return providerPackageName;
            }

            @Override
            public boolean isLimitAdTrackingEnabled() {
                return limitAdTrackingEnabled;
            }
        };
    }
}
