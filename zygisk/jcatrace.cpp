#include <sys/types.h>
#include <sys/stat.h>

#include "zygisk.hpp"

#include <android/log.h>

#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>

#include <string>
#include <vector>

#define LOGI(...) __android_log_print(ANDROID_LOG_INFO, "JCATrace", __VA_ARGS__)
#define LOGE(...) __android_log_print(ANDROID_LOG_ERROR, "JCATrace", __VA_ARGS__)

static const char *kDexNames[] = {
    "jcatrace-classes.dex",
    "jcatrace-classes2.dex",
    "jcatrace-classes3.dex",
    "jcatrace-classes4.dex",
};

static const char *kTargetFiles[] = {
    "/system/etc/jcatrace-targets",
    "/data/adb/modules/jcacryptotracer/config/targets",
};

struct MappedDex {
    void *addr;
    size_t len;
};

static std::string trim_copy(const char *s) {
    if (s == nullptr) return "";
    std::string line(s);
    while (!line.empty()) {
        char c = line.back();
        if (c == '\n' || c == '\r' || c == ' ' || c == '\t') line.pop_back();
        else break;
    }
    size_t i = 0;
    while (i < line.size() && (line[i] == ' ' || line[i] == '\t')) i++;
    if (i > 0) line.erase(0, i);
    return line;
}

static bool line_matches(const std::string &line, const std::string &proc) {
    if (line.empty() || line[0] == '#') return false;
    if (line == proc) return true;
    if (proc.size() > line.size() && proc.compare(0, line.size(), line) == 0) {
        char next = proc[line.size()];
        if (next == ':' || next == '.') return true;
    }
    return false;
}

static bool file_targets(const char *path, const std::string &proc) {
    FILE *f = fopen(path, "r");
    if (f == nullptr) return false;
    char buf[1024];
    bool matched = false;
    while (fgets(buf, sizeof(buf), f) != nullptr) {
        std::string line = trim_copy(buf);
        if (line.empty() || line[0] == '#') continue;
        if (line_matches(line, proc)) {
            matched = true;
            break;
        }
    }
    fclose(f);
    return matched;
}

static bool is_targeted(const std::string &proc) {
    if (proc.empty()) return false;
    for (const char *path : kTargetFiles) {
        if (file_targets(path, proc)) return true;
    }
    return false;
}

static bool map_file(const char *path, MappedDex *out) {
    int fd = open(path, O_RDONLY | O_CLOEXEC);
    if (fd < 0) return false;
    struct stat st {};
    if (fstat(fd, &st) != 0 || st.st_size < 8) {
        close(fd);
        return false;
    }
    void *addr = mmap(nullptr, (size_t) st.st_size, PROT_READ | PROT_WRITE, MAP_PRIVATE, fd, 0);
    int saved = errno;
    close(fd);
    if (addr == MAP_FAILED) {
        LOGE("mmap %s failed: %s", path, strerror(saved));
        return false;
    }
    auto *magic = static_cast<unsigned char *>(addr);
    if (!(magic[0] == 'd' && magic[1] == 'e' && magic[2] == 'x' && magic[3] == '\n')) {
        LOGE("%s is not a dex file", path);
        munmap(addr, (size_t) st.st_size);
        return false;
    }
    out->addr = addr;
    out->len = (size_t) st.st_size;
    return true;
}

static bool check_jni(JNIEnv *env, const char *where) {
    if (!env->ExceptionCheck()) return true;
    LOGE("JNI exception at %s", where);
    env->ExceptionDescribe();
    env->ExceptionClear();
    return false;
}

class TraceModule : public zygisk::ModuleBase {
public:
    void onLoad(zygisk::Api *api, JNIEnv *env) override {
        this->api = api;
        this->env = env;
    }

    void preAppSpecialize(zygisk::AppSpecializeArgs *args) override {
        if (args->nice_name == nullptr) {
            api->setOption(zygisk::DLCLOSE_MODULE_LIBRARY);
            return;
        }
        const char *raw = env->GetStringUTFChars(args->nice_name, nullptr);
        if (raw == nullptr) {
            api->setOption(zygisk::DLCLOSE_MODULE_LIBRARY);
            return;
        }
        proc = raw;
        env->ReleaseStringUTFChars(args->nice_name, raw);
        if (!is_targeted(proc)) {
            api->setOption(zygisk::DLCLOSE_MODULE_LIBRARY);
            return;
        }

        const char *dirs[] = {
            "/system/framework",
            "/data/adb/modules/jcacryptotracer/system/framework",
        };
        for (const char *dir : dirs) {
            if (!dexes.empty()) break;
            for (const char *name : kDexNames) {
                std::string path = std::string(dir) + "/" + name;
                MappedDex mapped {};
                if (!map_file(path.c_str(), &mapped)) continue;
                dexes.push_back(mapped);
                LOGI("mapped %s (%zu bytes) for %s", path.c_str(), mapped.len, proc.c_str());
            }
        }
        if (dexes.empty()) {
            LOGE("no jcatrace-classes*.dex readable; cannot inject %s", proc.c_str());
            return;
        }
        targeted = true;
    }

    void postAppSpecialize(const zygisk::AppSpecializeArgs *args) override {
        (void) args;
        if (!targeted) return;
        if (!load_and_hook()) {
            LOGE("provider inject failed in %s", proc.c_str());
        }
    }

private:
    zygisk::Api *api = nullptr;
    JNIEnv *env = nullptr;
    bool targeted = false;
    std::string proc;
    std::vector<MappedDex> dexes;

    bool load_and_hook() {
        jclass bbCls = env->FindClass("java/nio/ByteBuffer");
        if (!check_jni(env, "FindClass ByteBuffer") || bbCls == nullptr) return false;
        jobjectArray arr = env->NewObjectArray((jsize) dexes.size(), bbCls, nullptr);
        if (!check_jni(env, "NewObjectArray") || arr == nullptr) return false;
        for (jsize i = 0; i < (jsize) dexes.size(); i++) {
            jobject buf = env->NewDirectByteBuffer(dexes[i].addr, (jlong) dexes[i].len);
            if (!check_jni(env, "NewDirectByteBuffer") || buf == nullptr) return false;
            env->SetObjectArrayElement(arr, i, buf);
            if (!check_jni(env, "SetObjectArrayElement")) return false;
        }

        jclass loaderCls = env->FindClass("java/lang/ClassLoader");
        if (!check_jni(env, "FindClass ClassLoader") || loaderCls == nullptr) return false;
        jmethodID getSystem = env->GetStaticMethodID(
            loaderCls, "getSystemClassLoader", "()Ljava/lang/ClassLoader;");
        if (!check_jni(env, "getSystemClassLoader id") || getSystem == nullptr) return false;
        jobject parent = env->CallStaticObjectMethod(loaderCls, getSystem);
        if (!check_jni(env, "getSystemClassLoader") || parent == nullptr) return false;

        jclass imCls = env->FindClass("dalvik/system/InMemoryDexClassLoader");
        if (!check_jni(env, "FindClass InMemoryDexClassLoader") || imCls == nullptr) return false;
        jmethodID ctor = env->GetMethodID(
            imCls, "<init>", "([Ljava/nio/ByteBuffer;Ljava/lang/ClassLoader;)V");
        if (!check_jni(env, "InMemoryDexClassLoader <init>") || ctor == nullptr) return false;
        jobject loader = env->NewObject(imCls, ctor, arr, parent);
        if (!check_jni(env, "new InMemoryDexClassLoader") || loader == nullptr) return false;

        jmethodID loadClass = env->GetMethodID(
            loaderCls, "loadClass", "(Ljava/lang/String;)Ljava/lang/Class;");
        if (!check_jni(env, "loadClass id") || loadClass == nullptr) return false;
        jstring name = env->NewStringUTF("jcatracer.Bootstrap");
        jclass boot = (jclass) env->CallObjectMethod(loader, loadClass, name);
        if (!check_jni(env, "loadClass jcatracer.Bootstrap") || boot == nullptr) return false;

        jmethodID hook = env->GetStaticMethodID(boot, "hook", "(Ljava/lang/String;)V");
        if (!check_jni(env, "hook id") || hook == nullptr) return false;
        jstring hinted = env->NewStringUTF(proc.c_str());
        if (!check_jni(env, "NewStringUTF proc") || hinted == nullptr) return false;
        LOGI("calling Bootstrap.hook in %s", proc.c_str());
        env->CallStaticVoidMethod(boot, hook, hinted);
        if (!check_jni(env, "Bootstrap.hook")) return false;
        return true;
    }
};

REGISTER_ZYGISK_MODULE(TraceModule)
