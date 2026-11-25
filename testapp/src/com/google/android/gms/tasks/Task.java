package com.google.android.gms.tasks;

/** Stand-in for the app's own class. */
public abstract class Task<TResult> {
    public abstract TResult getResult();
}
