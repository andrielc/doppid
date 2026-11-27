// DoppId, Zygisk part.
//
// Gives one chosen app a different device identity without touching any other
// process on the phone. Nothing happens unless the process being started belongs
// to a package that has a file under /data/adb/doppid/targets/.
//
// Everything is done with the JNI hooks of the Zygisk API, on native methods of
// the framework. Nothing is injected into the app's Java code: no dex, no change
// to its class loader, no worker thread. That keeps it out of the way of apps
// compiled ahead of time, where replacing classes is not safe.
//
//   advertising id     Play Services answers a Binder call with the id as a
//                      string. BinderProxy's native transact swaps that string
//                      for the configured one before the app reads the reply.
//   app set id         Play Services delivers this one through a callback, in a
//                      Binder transaction that enters the app. The callback's
//                      interface is checked with Parcel.nativeEnforceInterface,
//                      and the first string read after that is the id:
//                      Parcel.nativeReadString16 swaps it.
//   Widevine device id MediaDrm.getPropertyByteArray is replaced. Only the
//                      "deviceUniqueId" property changes.
//   android id         Not handled here. It comes from a per-app system setting,
//                      which the module's command line tool changes.
//
// Order of events for a new app process
//
//   preAppSpecialize   Still zygote, root privileges: the module asks its root
//                      companion whether the package is a target and, if so, for
//                      its values. The hooks are installed right there.

#include <android/log.h>

#include <fcntl.h>
#include <pthread.h>
#include <sys/socket.h>
#include <unistd.h>

#include <cstdio>
#include <cstring>
#include <string>
#include <vector>

#include "zygisk.hpp"

using zygisk::AppSpecializeArgs;
using zygisk::ModuleBase;

namespace {

constexpr char kLogTag[] = "DoppId";
constexpr char kDataDir[] = "/data/adb/doppid";
constexpr char kTargetDir[] = "/data/adb/doppid/targets";

// Play Services names the Binder interfaces involved this way.
constexpr char kAdvertisingDescriptor[] =
    "com.google.android.gms.ads.identifier.internal.IAdvertisingIdService";
constexpr char kAdvertisingDescriptorLegacy[] =
    "com.google.android.gms.ads.identifier.service.IAdvertisingIdService";
constexpr char kAppSetDescriptor[] = "com.google.android.gms.appset.internal.IAppSetService";
constexpr char kAppSetCallbackDescriptor[] =
    "com.google.android.gms.appset.internal.IAppSetIdCallback";

// AIDL numbers the methods of an interface from 1. In both services the first
// method is the one that asks for the id.
constexpr jint kFirstMethod = 1;

// A string in a Parcel is a 32-bit length followed by the characters in UTF-16.
constexpr uint32_t kUuidLength = 36;
constexpr size_t kUuidBytes = kUuidLength * 2;

// How many Binder proxies have their interface descriptor remembered.
constexpr size_t kDescriptorCacheSize = 16;

// The Widevine device unique id is 32 bytes long.
constexpr size_t kWidevineIdBytes = 32;

// The values configured for the process being started. A field left empty is not spoofed.
struct Identity {
    std::string process;
    std::string advertisingId;
    std::string appSetId;
    std::vector<jbyte> widevineId;
    bool trace = false;

    bool wantsBinder() const {
        return !advertisingId.empty() || !appSetId.empty();
    }
};

Identity gIdentity;

#define LOGI(...) __android_log_print(ANDROID_LOG_INFO, kLogTag, __VA_ARGS__)
#define LOGE(...) __android_log_print(ANDROID_LOG_ERROR, kLogTag, __VA_ARGS__)

// ---------------------------------------------------------------------------------------------
// Files and values
// ---------------------------------------------------------------------------------------------

std::string trim(const std::string &text) {
    size_t begin = text.find_first_not_of(" \t\r\n");
    if (begin == std::string::npos) {
        return std::string();
    }
    size_t end = text.find_last_not_of(" \t\r\n");
    return text.substr(begin, end - begin + 1);
}

// whole file, or empty when it cannot be read
std::string read_file(const char *path) {
    FILE *file = fopen(path, "re");
    if (file == nullptr) {
        return std::string();
    }
    std::string out;
    char buffer[4096];
    size_t count;
    while ((count = fread(buffer, 1, sizeof(buffer), file)) > 0) {
        out.append(buffer, count);
    }
    fclose(file);
    return out;
}

// whole string to a socket, false on error; a short write is retried.
bool write_all(int socket, const std::string &data) {
    size_t sent = 0;
    while (sent < data.size()) {
        ssize_t count = write(socket, data.data() + sent, data.size() - sent);
        if (count <= 0) {
            return false;
        }
        sent += static_cast<size_t>(count);
    }
    return true;
}

// value of `key` in a "key=value" file, or empty
std::string value_of(const std::string &text, const char *key) {
    const std::string prefix = std::string(key) + "=";
    size_t pos = 0;
    while (pos < text.size()) {
        size_t end = text.find('\n', pos);
        if (end == std::string::npos) {
            end = text.size();
        }
        std::string line = text.substr(pos, end - pos);
        if (line.compare(0, prefix.size(), prefix) == 0) {
            return trim(line.substr(prefix.size()));
        }
        pos = end + 1;
    }
    return std::string();
}

// "com.example.app:service" becomes "com.example.app"
std::string package_of(const std::string &process) {
    size_t colon = process.find(':');
    return colon == std::string::npos ? process : process.substr(0, colon);
}

// UTF-8 bytes of a Java string, or empty
std::string utf8_of(JNIEnv *env, jstring value) {
    if (value == nullptr) {
        return std::string();
    }
    const char *chars = env->GetStringUTFChars(value, nullptr);
    if (chars == nullptr) {
        return std::string();
    }
    std::string out(chars);
    env->ReleaseStringUTFChars(value, chars);
    return out;
}

// whether a Java string is exactly the given UTF-8 text, by its UTF-16 units
bool utf16_equals(JNIEnv *env, jstring value, const char *text) {
    jsize expected = static_cast<jsize>(strlen(text));
    if (value == nullptr || env->GetStringLength(value) != expected) {
        return false;
    }
    const jchar *units = env->GetStringChars(value, nullptr);
    if (units == nullptr) {
        return false;
    }
    bool equal = true;
    for (jsize i = 0; i < expected && equal; i++) {
        equal = units[i] == static_cast<unsigned char>(text[i]);
    }
    env->ReleaseStringChars(value, units);
    return equal;
}

int hex_digit(char c) {
    if (c >= '0' && c <= '9') {
        return c - '0';
    }
    if (c >= 'a' && c <= 'f') {
        return c - 'a' + 10;
    }
    if (c >= 'A' && c <= 'F') {
        return c - 'A' + 10;
    }
    return -1;
}

// bytes of a hex string, or empty when the string is not valid even-length hex
std::vector<jbyte> decode_hex(const std::string &hex) {
    std::vector<jbyte> out;
    if (hex.empty() || hex.size() % 2 != 0) {
        return out;
    }
    for (size_t i = 0; i < hex.size(); i += 2) {
        int high = hex_digit(hex[i]);
        int low = hex_digit(hex[i + 1]);
        if (high < 0 || low < 0) {
            return std::vector<jbyte>();
        }
        out.push_back(static_cast<jbyte>((high << 4) | low));
    }
    return out;
}

// The values configured for the process being started; fields stay empty when not configured.
// The device-wide ids come from the data directory, the per-app ones from the target's file.
Identity parse_target(const std::string &process, const std::string &config) {
    Identity identity;
    identity.process = process;

    identity.advertisingId = value_of(config, "advertising_id");
    identity.appSetId = value_of(config, "app_set_id");
    identity.widevineId = decode_hex(value_of(config, "widevine_id"));
    if (identity.widevineId.size() != kWidevineIdBytes) {
        identity.widevineId.clear();
    }
    identity.trace = value_of(config, "trace") == "1";
    return identity;
}

// The configuration of the process's package, or empty when the process is not a
// target: the device-wide ids followed by the package's own file. The files live
// under /data/adb, which SELinux keeps the forked zygote out of, so they are
// fetched through the module's root companion. A direct read is tried afterwards,
// for the setups that do not need the companion.
std::string target_config(zygisk::Api *api, const std::string &process) {
    std::string package = package_of(process);

    int socket = api->connectCompanion();
    if (socket >= 0) {
        std::string request = process + "\n";
        if (write_all(socket, request)) {
            shutdown(socket, SHUT_WR);

            std::string reply;
            char buffer[4096];
            ssize_t count;
            while ((count = read(socket, buffer, sizeof(buffer))) > 0) {
                reply.append(buffer, count);
            }
            if (reply.compare(0, 2, "1\n") == 0) {
                close(socket);
                return reply.substr(2);
            }
        }
        close(socket);
    }

    std::string target = read_file((std::string(kTargetDir) + "/" + package).c_str());
    std::string device = read_file((std::string(kDataDir) + "/device").c_str());
    return target.empty() ? std::string() : device + "\n" + target;
}

} // namespace

// companion_handler: answers, from a root process, whether a process is a target.
// Request: the process name, in one line. Reply: "1\n" followed by the device-wide
// ids and the package's own file, or "0\n" when the package is not a target.
void companion_handler(int socket) {
    std::string request;
    char buffer[256];
    ssize_t count;
    while (request.find('\n') == std::string::npos &&
           (count = read(socket, buffer, sizeof(buffer))) > 0) {
        request.append(buffer, count);
    }

    std::string target =
        read_file((std::string(kTargetDir) + "/" + package_of(trim(request))).c_str());
    std::string device = read_file((std::string(kDataDir) + "/device").c_str());
    std::string reply = target.empty() ? "0\n" : "1\n" + device + "\n" + target;
    write_all(socket, reply);
}

REGISTER_ZYGISK_COMPANION(companion_handler)

namespace {

// ---------------------------------------------------------------------------------------------
// Widevine device id
// ---------------------------------------------------------------------------------------------

using GetPropertyByteArray = jbyteArray (*)(JNIEnv *, jobject, jstring);

GetPropertyByteArray gOriginalGetPropertyByteArray = nullptr;

jbyteArray get_property_byte_array(JNIEnv *env, jobject self, jstring name) {
    jbyteArray original = gOriginalGetPropertyByteArray(env, self, name);
    if (gIdentity.widevineId.empty() || name == nullptr || original == nullptr) {
        return original;
    }
    const char *property = env->GetStringUTFChars(name, nullptr);
    bool is_device_id = property != nullptr && strcmp(property, "deviceUniqueId") == 0;
    if (property != nullptr) {
        env->ReleaseStringUTFChars(name, property);
    }
    if (!is_device_id) {
        return original;
    }

    env->DeleteLocalRef(original);
    jsize size = static_cast<jsize>(gIdentity.widevineId.size());
    jbyteArray replacement = env->NewByteArray(size);
    if (replacement != nullptr) {
        env->SetByteArrayRegion(replacement, 0, size, gIdentity.widevineId.data());
    }
    return replacement;
}

// ---------------------------------------------------------------------------------------------
// Advertising id: the reply of a Play Services Binder service
// ---------------------------------------------------------------------------------------------

// The native method behind IBinder.transact(int, Parcel, Parcel, int).
using Transact = jboolean (*)(JNIEnv *, jobject, jint, jobject, jobject, jint);

Transact gOriginalTransact = nullptr;

// Members of the framework the hooks need. Resolved once, in preAppSpecialize,
// where there is no Java frame on the stack.
struct Framework {
    jmethodID marshall = nullptr;
    jmethodID unmarshall = nullptr;
    jmethodID setDataPosition = nullptr;
    jmethodID getInterfaceDescriptor = nullptr;
} gFramework;

// The method, or nullptr with the exception cleared when it is not there. A missing
// framework member must leave the module standing aside, not abort the app process.
jmethodID find_method(JNIEnv *env, jclass clazz, const char *name, const char *signature) {
    jmethodID method = env->GetMethodID(clazz, name, signature);
    if (env->ExceptionCheck()) {
        env->ExceptionClear();
        return nullptr;
    }
    return method;
}

// Keeps a hook out of calls made from inside itself.
thread_local bool gInsideHook = false;

class InsideHook {
  public:
    InsideHook() : previous_(gInsideHook) {
        gInsideHook = true;
    }
    ~InsideHook() {
        gInsideHook = previous_;
    }

  private:
    bool previous_;
};

// The interface descriptors asked so far, by proxy. Binder proxies live as long
// as the connections that created them, so a handful of entries covers an app.
struct DescriptorEntry {
    jobject proxy = nullptr; // weak global reference
    std::string descriptor;
};

DescriptorEntry gDescriptors[kDescriptorCacheSize];
size_t gDescriptorNext = 0;
pthread_mutex_t gDescriptorMutex = PTHREAD_MUTEX_INITIALIZER;

class MutexLock {
  public:
    MutexLock() {
        pthread_mutex_lock(&gDescriptorMutex);
    }
    ~MutexLock() {
        pthread_mutex_unlock(&gDescriptorMutex);
    }
};

std::string descriptor_of(JNIEnv *env, jobject proxy) {
    {
        MutexLock lock;
        for (const DescriptorEntry &entry : gDescriptors) {
            if (entry.proxy != nullptr && env->IsSameObject(proxy, entry.proxy)) {
                return entry.descriptor;
            }
        }
    }

    std::string descriptor;
    {
        InsideHook inside;
        auto value = (jstring)env->CallObjectMethod(proxy, gFramework.getInterfaceDescriptor);
        descriptor = utf8_of(env, value);
        env->DeleteLocalRef(value);
    }
    if (env->ExceptionCheck()) {
        env->ExceptionClear();
        return std::string();
    }

    MutexLock lock;
    DescriptorEntry &entry = gDescriptors[gDescriptorNext];
    gDescriptorNext = (gDescriptorNext + 1) % kDescriptorCacheSize;
    if (entry.proxy != nullptr) {
        env->DeleteWeakGlobalRef(entry.proxy);
    }
    entry.proxy = env->NewWeakGlobalRef(proxy);
    entry.descriptor = descriptor;
    return descriptor;
}

uint32_t read_u32(const std::vector<jbyte> &bytes, size_t at) {
    return static_cast<uint8_t>(bytes[at]) | (static_cast<uint8_t>(bytes[at + 1]) << 8) |
           (static_cast<uint8_t>(bytes[at + 2]) << 16) |
           (static_cast<uint32_t>(static_cast<uint8_t>(bytes[at + 3])) << 24);
}

char utf16_char(const std::vector<jbyte> &bytes, size_t at) {
    return bytes[at + 1] == 0 ? static_cast<char>(bytes[at]) : '\0';
}

// A UUID as a Parcel string: the length, then 36 characters in UTF-16.
bool is_uuid_at(const std::vector<jbyte> &bytes, size_t at) {
    if (at + 4 + kUuidBytes > bytes.size() || read_u32(bytes, at) != kUuidLength) {
        return false;
    }
    for (size_t i = 0; i < kUuidLength; i++) {
        char c = utf16_char(bytes, at + 4 + 2 * i);
        bool dash = i == 8 || i == 13 || i == 18 || i == 23;
        if (dash ? c != '-' : hex_digit(c) < 0) {
            return false;
        }
    }
    return true;
}

// Writes a 36-character string over the UUID at `at`. Same length, so nothing
// else in the Parcel moves.
void put_uuid(std::vector<jbyte> &bytes, size_t at, const std::string &id) {
    for (size_t i = 0; i < kUuidLength && i < id.size(); i++) {
        bytes[at + 4 + 2 * i] = static_cast<jbyte>(id[i]);
        bytes[at + 4 + 2 * i + 1] = 0;
    }
}

std::string hex_head(const std::vector<jbyte> &bytes, size_t limit) {
    std::string out;
    char cell[4];
    for (size_t i = 0; i < bytes.size() && i < limit; i++) {
        snprintf(cell, sizeof(cell), "%02x", static_cast<uint8_t>(bytes[i]));
        out += cell;
    }
    return out;
}

// The bytes of a reply, or empty when the Parcel cannot be read.
std::vector<jbyte> reply_bytes(JNIEnv *env, jobject reply) {
    auto array = (jbyteArray)env->CallObjectMethod(reply, gFramework.marshall);
    if (env->ExceptionCheck() || array == nullptr) {
        env->ExceptionClear();
        return std::vector<jbyte>();
    }
    jsize size = env->GetArrayLength(array);
    std::vector<jbyte> bytes(size);
    env->GetByteArrayRegion(array, 0, size, bytes.data());
    env->DeleteLocalRef(array);
    return bytes;
}

// Swaps the UUID in a reply for the configured id. Returns true when it did.
bool rewrite_reply(JNIEnv *env, jobject reply, const std::string &id) {
    if (id.size() != kUuidLength) {
        return false;
    }
    std::vector<jbyte> bytes = reply_bytes(env, reply);
    if (bytes.empty()) {
        return false;
    }

    // Ints are written to Parcel offsets that are multiples of four.
    size_t at;
    for (at = 0; at + 4 + kUuidBytes <= bytes.size() && !is_uuid_at(bytes, at); at += 4) {
    }
    if (at + 4 + kUuidBytes > bytes.size()) {
        return false;
    }
    put_uuid(bytes, at, id);

    auto array = env->NewByteArray(static_cast<jsize>(bytes.size()));
    if (array == nullptr) {
        env->ExceptionClear();
        return false;
    }
    env->SetByteArrayRegion(array, 0, static_cast<jsize>(bytes.size()), bytes.data());
    env->CallVoidMethod(reply, gFramework.unmarshall, array, 0, static_cast<jsize>(bytes.size()));
    env->CallVoidMethod(reply, gFramework.setDataPosition, 0);
    env->DeleteLocalRef(array);
    if (env->ExceptionCheck()) {
        env->ExceptionClear();
        return false;
    }
    return true;
}

jboolean binder_transact(JNIEnv *env, jobject proxy, jint code, jobject data, jobject reply,
                         jint flags) {
    jboolean delivered = gOriginalTransact(env, proxy, code, data, reply, flags);
    if (!delivered || reply == nullptr || gInsideHook) {
        return delivered;
    }
    // Outside the trace mode only the first method of an interface is looked at.
    bool watched = code == kFirstMethod || (gIdentity.trace && code <= 4);
    if (!watched) {
        return delivered;
    }

    InsideHook inside;
    std::string descriptor = descriptor_of(env, proxy);

    // The trace mode logs what crosses the first few transaction codes of any
    // interface. It is how the layout of a new service gets learned.
    if (gIdentity.trace && code <= 4) {
        std::vector<jbyte> bytes = reply_bytes(env, reply);
        LOGI("%s: transact code %d on %s, %zu bytes of reply: %s", gIdentity.process.c_str(), code,
             descriptor.c_str(), bytes.size(), hex_head(bytes, 96).c_str());
    }
    if (code != kFirstMethod) {
        return delivered;
    }

    // Play Services that return the id in the reply, as the advertising id
    // service does. The app set service of today answers through a callback
    // instead; should one return it here, this covers it too.
    const std::string *replacement = nullptr;
    const char *what = nullptr;
    if (descriptor == kAdvertisingDescriptor || descriptor == kAdvertisingDescriptorLegacy) {
        replacement = &gIdentity.advertisingId;
        what = "advertising id";
    } else if (descriptor == kAppSetDescriptor) {
        replacement = &gIdentity.appSetId;
        what = "app set id";
    }
    if (replacement != nullptr && !replacement->empty() &&
        rewrite_reply(env, reply, *replacement)) {
        LOGI("%s: %s replaced in the reply", gIdentity.process.c_str(), what);
    }
    return delivered;
}

// ---------------------------------------------------------------------------------------------
// App set id: a callback from Play Services
// ---------------------------------------------------------------------------------------------

using EnforceInterface = void (*)(JNIEnv *, jclass, jlong, jstring);
using ReadString16 = jstring (*)(JNIEnv *, jclass, jlong);
using ReadInt = jint (*)(JNIEnv *, jclass, jlong);

EnforceInterface gOriginalEnforceInterface = nullptr;
ReadString16 gOriginalReadString16 = nullptr;
ReadInt gOriginalReadInt = nullptr;

// True, on a thread, between the moment the app set callback's interface is
// checked and the moment the callback's id is read. The parcel is remembered too:
// a string read for another parcel must not be touched.
thread_local bool gInAppSetCallback = false;
thread_local jlong gAppSetParcel = 0;

void parcel_enforce_interface(JNIEnv *env, jclass clazz, jlong parcel, jstring interface) {
    gOriginalEnforceInterface(env, clazz, parcel, interface);
    if (gIdentity.appSetId.empty() || interface == nullptr || env->ExceptionCheck()) {
        return;
    }
    if (utf16_equals(env, interface, kAppSetCallbackDescriptor)) {
        gInAppSetCallback = true;
        gAppSetParcel = parcel;
        if (gIdentity.trace) {
            LOGI("%s: app set callback arriving", gIdentity.process.c_str());
        }
    }
}

// The callback carries the id as a Parcelable: a presence int, then the id. A null
// result has the int at zero and no string after it, so the flag has to be dropped
// here, or the next string read on this thread would be taken for the id.
jint parcel_read_int(JNIEnv *env, jclass clazz, jlong parcel) {
    jint value = gOriginalReadInt(env, clazz, parcel);
    if (gInAppSetCallback && parcel == gAppSetParcel && value == 0) {
        gInAppSetCallback = false;
        gAppSetParcel = 0;
        if (gIdentity.trace) {
            LOGI("%s: app set callback without an id", gIdentity.process.c_str());
        }
    }
    return value;
}

bool is_uuid(JNIEnv *env, jstring value) {
    if (value == nullptr || env->GetStringLength(value) != kUuidLength) {
        return false;
    }
    const jchar *units = env->GetStringChars(value, nullptr);
    if (units == nullptr) {
        return false;
    }
    bool valid = true;
    for (jsize i = 0; i < static_cast<jsize>(kUuidLength) && valid; i++) {
        bool dash = i == 8 || i == 13 || i == 18 || i == 23;
        valid =
            dash ? units[i] == '-' : hex_digit(static_cast<char>(units[i])) >= 0 && units[i] < 0x80;
    }
    env->ReleaseStringChars(value, units);
    return valid;
}

jstring parcel_read_string16(JNIEnv *env, jclass clazz, jlong parcel) {
    jstring value = gOriginalReadString16(env, clazz, parcel);
    if (!gInAppSetCallback || parcel != gAppSetParcel) {
        return value;
    }
    gInAppSetCallback = false;
    gAppSetParcel = 0;

    if (gIdentity.trace) {
        LOGI("%s: first string of the app set callback: %d characters%s", gIdentity.process.c_str(),
             value == nullptr ? 0 : env->GetStringLength(value),
             is_uuid(env, value) ? ", a UUID" : ", not a UUID");
    }
    if (!is_uuid(env, value)) {
        return value;
    }

    env->DeleteLocalRef(value);
    LOGI("%s: app set id replaced as it was read", gIdentity.process.c_str());
    return env->NewStringUTF(gIdentity.appSetId.c_str());
}

} // namespace

class DoppIdModule : public ModuleBase {
  public:
    void onLoad(zygisk::Api *api, JNIEnv *env) override {
        api_ = api;
        env_ = env;
    }

    void preAppSpecialize(AppSpecializeArgs *args) override {
        if (args->nice_name == nullptr) {
            return;
        }
        std::string process = utf8_of(env_, args->nice_name);
        gIdentity = parse_target(process, target_config(api_, process));
        if (!gIdentity.wantsBinder() && gIdentity.widevineId.empty()) {
            // Nothing to install here. Let Zygisk unload the module, so that an app
            // that is not a target does not carry it.
            api_->setOption(zygisk::DLCLOSE_MODULE_LIBRARY);
            return;
        }

        if (gIdentity.wantsBinder()) {
            hook_binder();
        }
        if (!gIdentity.appSetId.empty()) {
            hook_parcel();
        }
        if (!gIdentity.widevineId.empty()) {
            hook_media_drm();
        }

        LOGI("%s: target process (advertising id %s, app set id %s, widevine id %s%s)",
             gIdentity.process.c_str(), gIdentity.advertisingId.empty() ? "kept" : "spoofed",
             gIdentity.appSetId.empty() ? "kept" : "spoofed",
             gIdentity.widevineId.empty() ? "kept" : "spoofed",
             gIdentity.trace ? ", trace on" : "");
    }

  private:
    // The framework members a hook needs, resolved while there is no Java frame
    // on the stack. False when one of them is missing; the hook then stands aside.
    bool resolve_framework() {
        jclass parcel_class = env_->FindClass("android/os/Parcel");
        if (parcel_class == nullptr) {
            env_->ExceptionClear();
            return false;
        }
        gFramework.marshall = find_method(env_, parcel_class, "marshall", "()[B");
        gFramework.unmarshall = find_method(env_, parcel_class, "unmarshall", "([BII)V");
        gFramework.setDataPosition = find_method(env_, parcel_class, "setDataPosition", "(I)V");
        env_->DeleteLocalRef(parcel_class);

        jclass proxy_class = env_->FindClass("android/os/BinderProxy");
        if (proxy_class == nullptr) {
            env_->ExceptionClear();
            return false;
        }
        gFramework.getInterfaceDescriptor =
            find_method(env_, proxy_class, "getInterfaceDescriptor", "()Ljava/lang/String;");
        env_->DeleteLocalRef(proxy_class);

        return gFramework.marshall != nullptr && gFramework.unmarshall != nullptr &&
               gFramework.setDataPosition != nullptr &&
               gFramework.getInterfaceDescriptor != nullptr;
    }

    void hook_binder() {
        if (!resolve_framework()) {
            LOGE("%s: the framework members the Binder hooks need are missing, the advertising id "
                 "is left alone",
                 gIdentity.process.c_str());
            gIdentity.advertisingId.clear();
            return;
        }

        // Android 14 and newer keep the native method behind a Java wrapper, under
        // the name transactNative. Before that, transact itself was native.
        JNINativeMethod methods[] = {
            {const_cast<char *>("transactNative"),
             const_cast<char *>("(ILandroid/os/Parcel;Landroid/os/Parcel;I)Z"),
             reinterpret_cast<void *>(binder_transact)},
            {const_cast<char *>("transact"),
             const_cast<char *>("(ILandroid/os/Parcel;Landroid/os/Parcel;I)Z"),
             reinterpret_cast<void *>(binder_transact)},
        };
        api_->hookJniNativeMethods(env_, "android/os/BinderProxy", methods, 2);
        gOriginalTransact = reinterpret_cast<Transact>(methods[0].fnPtr);
        if (gOriginalTransact == nullptr) {
            gOriginalTransact = reinterpret_cast<Transact>(methods[1].fnPtr);
        }
        if (gOriginalTransact == nullptr) {
            LOGE("%s: neither BinderProxy.transactNative nor BinderProxy.transact is native here, "
                 "the advertising id is left alone",
                 gIdentity.process.c_str());
            gIdentity.advertisingId.clear();
        }
    }

    void hook_parcel() {
        // Since Android 14 the reading methods of Parcel are Java wrappers over
        // private static natives that take the native pointer. Earlier releases use
        // different, instance natives; there the hooks are not found and the app set
        // id is left alone.
        JNINativeMethod methods[] = {
            {const_cast<char *>("nativeEnforceInterface"),
             const_cast<char *>("(JLjava/lang/String;)V"),
             reinterpret_cast<void *>(parcel_enforce_interface)},
            {const_cast<char *>("nativeReadString16"), const_cast<char *>("(J)Ljava/lang/String;"),
             reinterpret_cast<void *>(parcel_read_string16)},
            {const_cast<char *>("nativeReadInt"), const_cast<char *>("(J)I"),
             reinterpret_cast<void *>(parcel_read_int)},
        };
        api_->hookJniNativeMethods(env_, "android/os/Parcel", methods, 3);
        gOriginalEnforceInterface = reinterpret_cast<EnforceInterface>(methods[0].fnPtr);
        gOriginalReadString16 = reinterpret_cast<ReadString16>(methods[1].fnPtr);
        gOriginalReadInt = reinterpret_cast<ReadInt>(methods[2].fnPtr);
        if (gOriginalEnforceInterface == nullptr || gOriginalReadString16 == nullptr) {
            LOGE("%s: Parcel.nativeEnforceInterface or Parcel.nativeReadString16 was not found, "
                 "app set id is left alone",
                 gIdentity.process.c_str());
            gIdentity.appSetId.clear();
            return;
        }
        if (gOriginalReadInt == nullptr) {
            LOGI("%s: Parcel.nativeReadInt is not native here; a null app set id cannot be told "
                 "apart from the ones that follow it",
                 gIdentity.process.c_str());
        }
    }

    void hook_media_drm() {
        JNINativeMethod method[] = {
            {const_cast<char *>("getPropertyByteArray"),
             const_cast<char *>("(Ljava/lang/String;)[B"),
             reinterpret_cast<void *>(get_property_byte_array)},
        };
        api_->hookJniNativeMethods(env_, "android/media/MediaDrm", method, 1);
        gOriginalGetPropertyByteArray = reinterpret_cast<GetPropertyByteArray>(method[0].fnPtr);
        if (gOriginalGetPropertyByteArray == nullptr) {
            LOGE("%s: MediaDrm.getPropertyByteArray was not found, widevine id is left alone",
                 gIdentity.process.c_str());
            gIdentity.widevineId.clear();
        }
    }

    zygisk::Api *api_ = nullptr;
    JNIEnv *env_ = nullptr;
};

REGISTER_ZYGISK_MODULE(DoppIdModule)
