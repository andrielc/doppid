package com.google.android.gms.appset;

/** Stand-in for the app's own class. */
public final class AppSetIdInfo {
    private final String id;
    private final int scope;

    public AppSetIdInfo(String id, int scope) {
        this.id = id;
        this.scope = scope;
    }

    public String getId() {
        return id;
    }

    public int getScope() {
        return scope;
    }
}
