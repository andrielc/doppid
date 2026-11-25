package io.spoofnewdev;

import com.google.common.util.concurrent.ListenableFuture;
import java.util.concurrent.Executor;

/**
 * A {@link ListenableFuture} that is already complete, for the shadows to return. It depends on
 * nothing but the interface itself, which every app that uses the AndroidX advertising id client
 * already carries.
 */
public final class CompletedFuture<T> implements ListenableFuture<T> {
    private final T value;

    public CompletedFuture(T value) {
        this.value = value;
    }

    @Override
    public void addListener(Runnable listener, Executor executor) {
        executor.execute(listener);
    }

    @Override
    public boolean cancel(boolean mayInterruptIfRunning) {
        return false;
    }

    @Override
    public boolean isCancelled() {
        return false;
    }

    @Override
    public boolean isDone() {
        return true;
    }

    @Override
    public T get() {
        return value;
    }

    @Override
    public T get(long timeout, java.util.concurrent.TimeUnit unit) {
        return value;
    }
}
