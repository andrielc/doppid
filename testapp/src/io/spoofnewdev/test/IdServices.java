package io.spoofnewdev.test;

import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.ServiceConnection;
import android.os.Binder;
import android.os.IBinder;
import android.os.Parcel;
import android.os.RemoteException;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;

/**
 * Talks to the stand-in the way the client libraries talk to Play Services: bind, then plain
 * Binder transactions with the interface descriptor as the token.
 */
final class IdServices {
    private IdServices() {}

    /**
     * Returns the reply with its position past the exception field, so that the caller reads the
     * method's result from there. The caller recycles it.
     */
    static Parcel call(Context context, String action, String descriptor, int code,
        IBinder argument) throws Exception {
        CountDownLatch connected = new CountDownLatch(1);
        IBinder[] service = new IBinder[1];
        ServiceConnection connection = new ServiceConnection() {
            @Override
            public void onServiceConnected(ComponentName name, IBinder binder) {
                service[0] = binder;
                connected.countDown();
            }

            @Override
            public void onServiceDisconnected(ComponentName name) {}
        };

        // Must not run on the main thread: the connection callback is delivered there.
        Intent intent = new Intent(context, MimicService.class).setAction(action);
        context.bindService(intent, connection, Context.BIND_AUTO_CREATE);
        try {
            if (!connected.await(5, TimeUnit.SECONDS)) {
                throw new IllegalStateException("the stand-in service did not connect");
            }

            Parcel data = Parcel.obtain();
            Parcel reply = Parcel.obtain();
            try {
                data.writeInterfaceToken(descriptor);
                if (argument != null) {
                    data.writeStrongBinder(argument);
                }
                service[0].transact(code, data, reply, 0);
                reply.readException();
                return reply;
            } finally {
                data.recycle();
            }
        } finally {
            context.unbindService(connection);
        }
    }

    /** The callback the app set id arrives through. Reads it the way the client library does. */
    static final class AppSetCallback extends Binder {
        private final CountDownLatch done = new CountDownLatch(1);
        private volatile String id;

        AppSetCallback() {
            attachInterface(null, MimicService.APP_SET_CALLBACK_DESCRIPTOR);
        }

        /** The id the service called back with, or null when it did not. */
        String awaitId() throws InterruptedException {
            return done.await(5, TimeUnit.SECONDS) ? id : null;
        }

        @Override
        protected boolean onTransact(int code, Parcel data, Parcel reply, int flags)
            throws RemoteException {
            data.enforceInterface(MimicService.APP_SET_CALLBACK_DESCRIPTOR);
            if (data.readInt() != 0) {
                id = data.readString();
                data.readInt(); // the scope
            }
            done.countDown();
            return true;
        }
    }
}
