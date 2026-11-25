package com.google.android.gms.appset;

import android.content.Context;
import com.google.android.gms.tasks.Tasks;
import io.spoofnewdev.Bridge;

/**
 * Shadow of the Play Services entry point for the app set id, loaded in front of the app's own
 * copy inside a target process.
 *
 * <p>The real class hands out a client that talks to Play Services. This one hands out a client
 * whose only call is already complete.
 */
public final class AppSet {
    /** Marker of the shadow. Only this class has it; {@code Bridge#verify} looks for it. */
    public static boolean SPOOFED = true;

    /** The app set id of the app's own developer group. */
    private static final int SCOPE_APP = 1;

    private AppSet() {}

    public static AppSetIdClient getClient(Context context) {
        AppSetIdInfo info = new AppSetIdInfo(Bridge.appSetId(), SCOPE_APP);
        return () -> Tasks.forResult(info);
    }
}
