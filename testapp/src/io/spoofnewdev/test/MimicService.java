package io.spoofnewdev.test;

import android.app.Service;
import android.content.Intent;
import android.os.Binder;
import android.os.IBinder;
import android.os.Parcel;
import android.os.RemoteException;

/**
 * Stand-in for the two Play Services services that hand out the advertising id and the app set id.
 *
 * <p>It lives in another process, so the probe reaches it through a real Binder proxy, and it
 * answers the same transaction codes and descriptors the real services use. Left alone, it returns
 * fixed UUIDs; any other value can only have come from the module's hook.
 *
 * <p>The two services deliver their id in different ways, and the stand-in keeps that difference.
 * The advertising id comes back in the reply. The app set id arrives later, in a transaction that
 * enters the caller: the caller passes a callback, and the service calls it.
 */
public final class MimicService extends Service {
    public static final String ACTION_ADVERTISING = "io.spoofnewdev.test.ADVERTISING";
    public static final String ACTION_APP_SET = "io.spoofnewdev.test.APP_SET";

    public static final String ADVERTISING_DESCRIPTOR =
        "com.google.android.gms.ads.identifier.internal.IAdvertisingIdService";
    public static final String APP_SET_DESCRIPTOR =
        "com.google.android.gms.appset.internal.IAppSetService";
    public static final String APP_SET_CALLBACK_DESCRIPTOR =
        "com.google.android.gms.appset.internal.IAppSetIdCallback";

    public static final String ORIGINAL_ADVERTISING_ID = "11111111-1111-4111-8111-111111111111";
    public static final String ORIGINAL_APP_SET_ID = "22222222-2222-4222-8222-222222222222";

    /** AIDL numbers the methods of an interface from 1. */
    public static final int METHOD_ID = 1;
    public static final int METHOD_LIMIT_AD_TRACKING = 2;

    @Override
    public IBinder onBind(Intent intent) {
        boolean isAppSet = ACTION_APP_SET.equals(intent.getAction());
        String descriptor = isAppSet ? APP_SET_DESCRIPTOR : ADVERTISING_DESCRIPTOR;

        Binder binder = new Binder() {
            @Override
            protected boolean onTransact(int code, Parcel data, Parcel reply, int flags)
                throws RemoteException {
                switch (code) {
                    case METHOD_ID:
                        reply.writeNoException();
                        if (isAppSet) {
                            // The callback is the first argument of the call, after the
                            // interface token. The id comes back to the caller as a
                            // Parcelable: present, then the id and the scope.
                            data.enforceInterface(APP_SET_DESCRIPTOR);
                            IBinder callback = data.readStrongBinder();
                            Parcel args = Parcel.obtain();
                            args.writeInterfaceToken(APP_SET_CALLBACK_DESCRIPTOR);
                            args.writeInt(1);
                            args.writeString(ORIGINAL_APP_SET_ID);
                            args.writeInt(1);
                            callback.transact(METHOD_ID, args, null, 0);
                            args.recycle();
                        } else {
                            reply.writeString(ORIGINAL_ADVERTISING_ID);
                        }
                        return true;
                    case METHOD_LIMIT_AD_TRACKING:
                        reply.writeNoException();
                        reply.writeInt(1);
                        return true;
                    default:
                        // Includes the interface descriptor, which the base class answers.
                        return super.onTransact(code, data, reply, flags);
                }
            }
        };
        binder.attachInterface(null, descriptor);
        return binder;
    }
}
