package com.google.android.gms.appset;

import android.content.Context;
import com.google.android.gms.tasks.Tasks;

/** Stand-in for the app's own entry point. Returns a fixed "original" id. */
public final class AppSet {
    private AppSet() {}

    public static AppSetIdClient getClient(Context context) {
        return () -> Tasks.forResult(new AppSetIdInfo("original-app-set-id", 1));
    }
}
