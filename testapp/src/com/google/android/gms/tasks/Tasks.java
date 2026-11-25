package com.google.android.gms.tasks;

/** Stand-in for the app's own class. */
public final class Tasks {
    private Tasks() {}

    public static <TResult> Task<TResult> forResult(TResult result) {
        return new Task<TResult>() {
            @Override
            public TResult getResult() {
                return result;
            }
        };
    }
}
