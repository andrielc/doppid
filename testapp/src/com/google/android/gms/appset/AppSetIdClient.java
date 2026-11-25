package com.google.android.gms.appset;

import com.google.android.gms.tasks.Task;

/** Stand-in for the app's own interface. */
public interface AppSetIdClient {
    Task<AppSetIdInfo> getAppSetIdInfo();
}
