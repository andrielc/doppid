package com.google.android.gms.tasks;

/** Compile-time twin of the app's own class. Never shipped in the dex. */
public abstract class Task<TResult> {
    public abstract TResult getResult();
}
