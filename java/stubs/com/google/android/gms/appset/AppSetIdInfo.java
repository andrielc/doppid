package com.google.android.gms.appset;

/** Compile-time twin of the app's own class. Never shipped in the dex. */
public final class AppSetIdInfo {
    public AppSetIdInfo(String id, int scope) {}

    public String getId() {
        throw new UnsupportedOperationException("twin");
    }

    public int getScope() {
        throw new UnsupportedOperationException("twin");
    }
}
