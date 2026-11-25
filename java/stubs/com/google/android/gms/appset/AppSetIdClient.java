package com.google.android.gms.appset;

import com.google.android.gms.tasks.Task;

/** Compile-time twin of the app's own interface. Never shipped in the dex. */
public interface AppSetIdClient {
    Task<AppSetIdInfo> getAppSetIdInfo();
}
