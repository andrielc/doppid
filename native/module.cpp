// SpoofNewDev, Zygisk part.
//
// Gives one chosen app a different device identity without touching any other
// process on the phone. Nothing happens unless the process being started belongs
// to a package that has a file under /data/adb/spoofnewdev/targets/.
//
// What changes inside a target process
//
//   advertising id, app set id   The app's copies of the Play Services client
//                                classes are shadowed: a small dex is put in
//                                front of the app's own dex list, so the class
//                                loader finds ours first. Ours return the
//                                configured values.
//   Widevine device id           The native method MediaDrm.getPropertyByteArray
//                                is hooked through the Zygisk API. Only the
//                                "deviceUniqueId" property is replaced.
//   android id                   Not handled here. It comes from a per-app system
//                                setting, which the module's command line tool
//                                changes.
//
// Order of events for a new app process
//
//   preAppSpecialize   Still zygote, root privileges: the module asks its root
//                      companion whether the package is a target and, if so, for
//                      its values. The dex bytes are read and the native hook is
//                      installed.
//   postAppSpecialize  Already inside the app's sandbox: a thread waits for the
//                      app's class loader, puts the dex in front of it and hands
//                      the values to the shadow classes.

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

constexpr char kLogTag[] = "SpoofNewDev";
constexpr char kTargetDir[] = "/data/adb/spoofnewdev/targets";
constexpr char kDexName[] = "classes.dex";
constexpr char kBridgeClass[] = "io.spoofnewdev.Bridge";

// The Widevine device unique id is 32 bytes long.
constexpr size_t kWidevineIdBytes = 32;

// The worker thread polls the main thread every 2 ms, for up to 15 seconds.
constexpr useconds_t kBindPollInterval = 2000;
constexpr int kBindPollAttempts = 7500;

// The values configured for the process being started. A field left empty is not spoofed.
struct Identity {
    std::string process;
    std::string advertisingId;
    std::string appSetId;
    std::vector<jbyte> widevineId;

    bool wantsDex() const {
        return !advertisingId.empty() || !appSetId.empty();
    }
};

Identity gIdentity;
std::vector<jbyte> gDex;
JavaVM *gVm = nullptr;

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

// whole file `name` inside the directory `dir_fd`, or empty when it cannot be read
std::vector<jbyte> read_file_at(int dir_fd, const char *name) {
    std::vector<jbyte> out;
    int fd = openat(dir_fd, name, O_RDONLY | O_CLOEXEC);
    if (fd < 0) {
        return out;
    }
    char buffer[65536];
    ssize_t count;
    while ((count = read(fd, buffer, sizeof(buffer))) > 0) {
        out.insert(out.end(), buffer, buffer + count);
    }
    close(fd);
    return out;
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

// the values configured for the process being started; fields stay empty when not configured
Identity parse_target(const std::string &process, const std::string &config) {
    Identity identity;
    identity.process = process;

    identity.advertisingId = value_of(config, "advertising_id");
    identity.appSetId = value_of(config, "app_set_id");
    identity.widevineId = decode_hex(value_of(config, "widevine_id"));
    if (identity.widevineId.size() != kWidevineIdBytes) {
        identity.widevineId.clear();
    }
    return identity;
}

// The configuration file of the process's package, or empty when the process is
// not a target. The files live under /data/adb, which SELinux keeps the forked
// zygote out of, so they are fetched through the module's root companion. A direct
// read is tried afterwards, for the setups that do not need the companion.
std::string target_config(zygisk::Api *api, const std::string &process) {
    int socket = api->connectCompanion();
    if (socket >= 0) {
        std::string request = process + "\n";
        write(socket, request.data(), request.size());
        shutdown(socket, SHUT_WR);

        std::string reply;
        char buffer[4096];
        ssize_t count;
        while ((count = read(socket, buffer, sizeof(buffer))) > 0) {
            reply.append(buffer, count);
        }
        close(socket);
        if (reply.compare(0, 2, "1\n") == 0) {
            return reply.substr(2);
        }
    }
    return read_file((std::string(kTargetDir) + "/" + package_of(process)).c_str());
}

} // namespace

// companion_handler: answers, from a root process, whether a process is a target.
// Request: the process name, in one line. Reply: "1\n" followed by the package's
// configuration file, or "0\n" when the package is not a target.
void companion_handler(int socket) {
    std::string request;
    char buffer[256];
    ssize_t count;
    while (request.find('\n') == std::string::npos &&
           (count = read(socket, buffer, sizeof(buffer))) > 0) {
        request.append(buffer, count);
    }

    std::string config =
        read_file((std::string(kTargetDir) + "/" + package_of(trim(request))).c_str());
    std::string reply = config.empty() ? "0\n" : "1\n" + config;
    write(socket, reply.data(), reply.size());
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
    if (utf8_of(env, name) != "deviceUniqueId") {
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
// Inside the app
// ---------------------------------------------------------------------------------------------

// Logs and clears a pending exception. Returns true when there was one.
bool report_exception(JNIEnv *env, const char *what) {
    if (!env->ExceptionCheck()) {
        return false;
    }
    LOGE("%s: %s failed, exception follows", gIdentity.process.c_str(), what);
    env->ExceptionDescribe();
    env->ExceptionClear();
    return true;
}

// The dex list of a class loader is not a public field. Called right after
// attaching, with no Java frame on the stack, which is the context the runtime
// treats as trusted.
void lift_hidden_api_restrictions(JNIEnv *env) {
    jclass vm_runtime_class = env->FindClass("dalvik/system/VMRuntime");
    jmethodID get_runtime =
        env->GetStaticMethodID(vm_runtime_class, "getRuntime", "()Ldalvik/system/VMRuntime;");
    jobject runtime = env->CallStaticObjectMethod(vm_runtime_class, get_runtime);
    jmethodID set_exemptions =
        env->GetMethodID(vm_runtime_class, "setHiddenApiExemptions", "([Ljava/lang/String;)V");

    jstring signature = env->NewStringUTF("L");
    jobjectArray signatures = env->NewObjectArray(1, env->FindClass("java/lang/String"), signature);
    env->CallVoidMethod(runtime, set_exemptions, signatures);

    report_exception(env, "lifting the hidden API restrictions");
}

// the thread group every thread of the process belongs to
jobject root_thread_group(JNIEnv *env, jobject thread) {
    jclass thread_class = env->FindClass("java/lang/Thread");
    jclass group_class = env->FindClass("java/lang/ThreadGroup");
    jmethodID get_group =
        env->GetMethodID(thread_class, "getThreadGroup", "()Ljava/lang/ThreadGroup;");
    jmethodID get_parent = env->GetMethodID(group_class, "getParent", "()Ljava/lang/ThreadGroup;");

    jobject group = env->CallObjectMethod(thread, get_group);
    while (true) {
        jobject parent = env->CallObjectMethod(group, get_parent);
        if (env->ExceptionCheck() || parent == nullptr) {
            env->ExceptionClear();
            break;
        }
        group = parent;
    }
    return group;
}

// The class loader the main thread is bound to, as a global reference, or
// nullptr when the app did not bind in time. The main thread carries the system
// class loader until the app is bound; a different one is the app's.
jobject wait_for_app_class_loader(JNIEnv *env) {
    jclass thread_class = env->FindClass("java/lang/Thread");
    jmethodID current_thread =
        env->GetStaticMethodID(thread_class, "currentThread", "()Ljava/lang/Thread;");
    jmethodID get_name = env->GetMethodID(thread_class, "getName", "()Ljava/lang/String;");
    jmethodID get_loader =
        env->GetMethodID(thread_class, "getContextClassLoader", "()Ljava/lang/ClassLoader;");
    jclass group_class = env->FindClass("java/lang/ThreadGroup");
    jmethodID active_count = env->GetMethodID(group_class, "activeCount", "()I");
    jmethodID enumerate = env->GetMethodID(group_class, "enumerate", "([Ljava/lang/Thread;)I");

    jclass loader_class = env->FindClass("java/lang/ClassLoader");
    jmethodID get_system_loader =
        env->GetStaticMethodID(loader_class, "getSystemClassLoader", "()Ljava/lang/ClassLoader;");
    jobject system_loader =
        env->NewGlobalRef(env->CallStaticObjectMethod(loader_class, get_system_loader));

    jobject result = nullptr;
    for (int attempt = 0; attempt < kBindPollAttempts && result == nullptr; attempt++) {
        env->PushLocalFrame(64);

        jobject me = env->CallStaticObjectMethod(thread_class, current_thread);
        jobject group = root_thread_group(env, me);

        // Threads may appear between the two calls, so ask for a few extra slots.
        jint count = env->CallIntMethod(group, active_count) + 8;
        jobjectArray threads = env->NewObjectArray(count, thread_class, nullptr);
        env->CallIntMethod(group, enumerate, threads);

        for (jint i = 0; i < count && result == nullptr; i++) {
            jobject thread = env->GetObjectArrayElement(threads, i);
            if (thread == nullptr ||
                utf8_of(env, (jstring)env->CallObjectMethod(thread, get_name)) != "main") {
                continue;
            }
            jobject loader = env->CallObjectMethod(thread, get_loader);
            if (loader != nullptr && !env->IsSameObject(loader, system_loader)) {
                result = env->NewGlobalRef(loader);
            }
        }

        env->PopLocalFrame(nullptr);
        if (result == nullptr) {
            usleep(kBindPollInterval);
        }
    }

    env->DeleteGlobalRef(system_loader);
    return result;
}

// value of an object field, looked up along the object's class chain
jobject object_field(JNIEnv *env, jobject object, const char *name, const char *signature) {
    jclass clazz = env->GetObjectClass(object);
    jfieldID field = env->GetFieldID(clazz, name, signature);
    env->DeleteLocalRef(clazz);
    return field == nullptr ? nullptr : env->GetObjectField(object, field);
}

// Loads the module's dex next to the app's loader and moves its dex element to
// the front of the app's own list, so that the shadow classes win any lookup.
bool put_dex_in_front(JNIEnv *env, jobject app_loader) {
    jsize size = static_cast<jsize>(gDex.size());
    jbyteArray bytes = env->NewByteArray(size);
    env->SetByteArrayRegion(bytes, 0, size, gDex.data());

    jclass buffer_class = env->FindClass("java/nio/ByteBuffer");
    jobject buffer = env->CallStaticObjectMethod(
        buffer_class, env->GetStaticMethodID(buffer_class, "wrap", "([B)Ljava/nio/ByteBuffer;"),
        bytes);

    jclass memory_loader_class = env->FindClass("dalvik/system/InMemoryDexClassLoader");
    jobject memory_loader =
        env->NewObject(memory_loader_class,
                       env->GetMethodID(memory_loader_class, "<init>",
                                        "(Ljava/nio/ByteBuffer;Ljava/lang/ClassLoader;)V"),
                       buffer, app_loader);

    jobject own_list = object_field(env, memory_loader, "pathList", "Ldalvik/system/DexPathList;");
    jobject app_list = object_field(env, app_loader, "pathList", "Ldalvik/system/DexPathList;");
    const char *elements_signature = "[Ldalvik/system/DexPathList$Element;";
    auto own_elements =
        (jobjectArray)object_field(env, own_list, "dexElements", elements_signature);
    auto app_elements =
        (jobjectArray)object_field(env, app_list, "dexElements", elements_signature);
    if (report_exception(env, "reading the dex lists") || own_elements == nullptr ||
        app_elements == nullptr) {
        return false;
    }

    jsize own_count = env->GetArrayLength(own_elements);
    jsize app_count = env->GetArrayLength(app_elements);
    jobjectArray merged = env->NewObjectArray(
        own_count + app_count, env->FindClass("dalvik/system/DexPathList$Element"), nullptr);
    for (jsize i = 0; i < own_count; i++) {
        env->SetObjectArrayElement(merged, i, env->GetObjectArrayElement(own_elements, i));
    }
    for (jsize i = 0; i < app_count; i++) {
        env->SetObjectArrayElement(merged, own_count + i,
                                   env->GetObjectArrayElement(app_elements, i));
    }

    jclass list_class = env->GetObjectClass(app_list);
    jfieldID dex_elements = env->GetFieldID(list_class, "dexElements", elements_signature);
    env->SetObjectField(app_list, dex_elements, merged);

    return !report_exception(env, "putting the dex in front");
}

void set_static_string(JNIEnv *env, jclass clazz, const char *name, const std::string &value) {
    if (value.empty()) {
        return;
    }
    jfieldID field = env->GetStaticFieldID(clazz, name, "Ljava/lang/String;");
    env->SetStaticObjectField(clazz, field, env->NewStringUTF(value.c_str()));
}

// Hands the values to the bridge class and logs which shadows took effect.
void publish_values(JNIEnv *env, jobject app_loader) {
    jclass loader_class = env->FindClass("java/lang/ClassLoader");
    jmethodID load_class =
        env->GetMethodID(loader_class, "loadClass", "(Ljava/lang/String;)Ljava/lang/Class;");
    jstring bridge_name = env->NewStringUTF(kBridgeClass);
    jclass bridge = (jclass)env->CallObjectMethod(app_loader, load_class, bridge_name);
    if (report_exception(env, "loading the bridge class") || bridge == nullptr) {
        return;
    }

    set_static_string(env, bridge, "advertisingId", gIdentity.advertisingId);
    set_static_string(env, bridge, "appSetId", gIdentity.appSetId);

    jmethodID verify = env->GetStaticMethodID(bridge, "verify", "()Ljava/lang/String;");
    jstring report = (jstring)env->CallStaticObjectMethod(bridge, verify);
    LOGI("%s: dex in front of the app, shadows %s", gIdentity.process.c_str(),
         utf8_of(env, report).c_str());
}

void run_in_app(JNIEnv *env) {
    lift_hidden_api_restrictions(env);

    jobject app_loader = wait_for_app_class_loader(env);
    if (app_loader == nullptr) {
        LOGE("%s: the app did not bind in time", gIdentity.process.c_str());
        return;
    }
    if (put_dex_in_front(env, app_loader)) {
        publish_values(env, app_loader);
    }
    env->DeleteGlobalRef(app_loader);
}

void *worker(void *) {
    JNIEnv *env = nullptr;
    if (gVm == nullptr || gVm->AttachCurrentThread(&env, nullptr) != JNI_OK || env == nullptr) {
        LOGE("%s: could not attach the worker thread", gIdentity.process.c_str());
        return nullptr;
    }
    run_in_app(env);
    gVm->DetachCurrentThread();
    return nullptr;
}

} // namespace

class SpoofNewDevModule : public ModuleBase {
  public:
    void onLoad(zygisk::Api *api, JNIEnv *env) override {
        api_ = api;
        env_ = env;
        env->GetJavaVM(&gVm);
    }

    void preAppSpecialize(AppSpecializeArgs *args) override {
        if (args->nice_name == nullptr) {
            return;
        }
        std::string process = utf8_of(env_, args->nice_name);
        gIdentity = parse_target(process, target_config(api_, process));
        if (!gIdentity.wantsDex() && gIdentity.widevineId.empty()) {
            return;
        }

        if (gIdentity.wantsDex()) {
            gDex = read_file_at(api_->getModuleDir(), kDexName);
            if (gDex.empty()) {
                LOGE("%s: %s is missing, advertising id and app set id are left alone",
                     gIdentity.process.c_str(), kDexName);
                gIdentity.advertisingId.clear();
                gIdentity.appSetId.clear();
            }
        }

        if (!gIdentity.widevineId.empty()) {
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

        LOGI("%s: target process (advertising id %s, app set id %s, widevine id %s)",
             gIdentity.process.c_str(), gIdentity.advertisingId.empty() ? "kept" : "spoofed",
             gIdentity.appSetId.empty() ? "kept" : "spoofed",
             gIdentity.widevineId.empty() ? "kept" : "spoofed");
    }

    void postAppSpecialize(const AppSpecializeArgs *) override {
        if (!gIdentity.wantsDex()) {
            return;
        }
        pthread_t thread;
        if (pthread_create(&thread, nullptr, worker, nullptr) != 0) {
            LOGE("%s: could not start the worker thread", gIdentity.process.c_str());
            return;
        }
        pthread_detach(thread);
    }

  private:
    zygisk::Api *api_ = nullptr;
    JNIEnv *env_ = nullptr;
};

REGISTER_ZYGISK_MODULE(SpoofNewDevModule)
