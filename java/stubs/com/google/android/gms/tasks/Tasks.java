package com.google.android.gms.tasks;

/** Compile-time twin of the app's own class. Never shipped in the dex. */
public final class Tasks {
    private Tasks() {}

    public static <TResult> Task<TResult> forResult(TResult result) {
        throw new UnsupportedOperationException("twin");
    }
}
