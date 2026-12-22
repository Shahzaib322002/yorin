#import "YorinJVM.h"
#ifdef YORIN_JVM
#import <Foundation/Foundation.h>
#include <jni.h>
#include <pthread.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

#define YORIN_JVM_EXPORT __attribute__((used, visibility("default")))

static JavaVM *vm;
static jclass hostClass;
static jmethodID callMethod;
static double createMs = -1, hostMs = -1;
static pthread_mutex_t startLock = PTHREAD_MUTEX_INITIALIZER;

static double now(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return t.tv_sec * 1e3 + t.tv_nsec / 1e6;
}

// The external (WebAssembly) converter the app registers before the VM starts (Yorin Dev, YorinJVM.h).
static yorin_convert_fn externalConverter;

YORIN_JVM_EXPORT void yorin_jvm_set_converter(yorin_convert_fn fn) { externalConverter = fn; }

static char *copy(const char *s) { return strdup(s ? s : ""); }

static char *describe(JNIEnv *env) {
    jthrowable error = (*env)->ExceptionOccurred(env);
    if (!error) return copy("unknown error");
    (*env)->ExceptionClear(env);
    jclass object = (*env)->FindClass(env, "java/lang/Object");
    jmethodID toString = (*env)->GetMethodID(env, object, "toString", "()Ljava/lang/String;");
    jstring text = (*env)->CallObjectMethod(env, error, toString);
    if ((*env)->ExceptionCheck(env) || !text) { (*env)->ExceptionClear(env); return copy("error"); }
    const char *utf = (*env)->GetStringUTFChars(env, text, NULL);
    char *out = copy(utf);
    (*env)->ReleaseStringUTFChars(env, text, utf);
    return out;
}

// NativeHostHttp.execute0: one request with URLSession, no redirects followed, no cookies kept.

@interface YorinNoRedirects : NSObject <NSURLSessionTaskDelegate>
@end
@implementation YorinNoRedirects
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task
    willPerformHTTPRedirection:(NSHTTPURLResponse *)response newRequest:(NSURLRequest *)request
    completionHandler:(void (^)(NSURLRequest *))completionHandler {
    completionHandler(nil);
}
@end

static NSURLSession *session(void) {
    static NSURLSession *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSURLSessionConfiguration *c = [NSURLSessionConfiguration ephemeralSessionConfiguration];
        c.HTTPCookieStorage = nil;
        c.HTTPShouldSetCookies = NO;
        c.HTTPCookieAcceptPolicy = NSHTTPCookieAcceptPolicyNever;
        c.URLCache = nil;
        c.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
        c.HTTPMaximumConnectionsPerHost = 6;
        shared = [NSURLSession sessionWithConfiguration:c delegate:[YorinNoRedirects new] delegateQueue:nil];
    });
    return shared;
}

static NSString *nsString(JNIEnv *env, jstring s) {
    if (!s) return nil;
    const jchar *chars = (*env)->GetStringChars(env, s, NULL);
    NSString *out = [NSString stringWithCharacters:chars length:(*env)->GetStringLength(env, s)];
    (*env)->ReleaseStringChars(env, s, chars);
    return out;
}

static jstring jString(JNIEnv *env, NSString *s) {
    NSUInteger n = s.length;
    unichar *buffer = malloc(sizeof(unichar) * (n ? n : 1));
    [s getCharacters:buffer range:NSMakeRange(0, n)];
    jstring out = (*env)->NewString(env, buffer, (jsize)n);
    free(buffer);
    return out;
}

/// One Set-Cookie line per cookie: URLSession joins repeated headers with ", ", which dates in Expires also contain.
static NSString *setCookieLine(NSHTTPCookie *c) {
    NSMutableString *line = [NSMutableString stringWithFormat:@"%@=%@", c.name, c.value];
    if (c.domain.length && [c.properties objectForKey:NSHTTPCookieDomain] && [c.domain hasPrefix:@"."])
        [line appendFormat:@"; Domain=%@", [c.domain substringFromIndex:1]];
    if (c.path.length) [line appendFormat:@"; Path=%@", c.path];
    if (c.expiresDate) [line appendFormat:@"; Max-Age=%ld", (long)MAX(0, [c.expiresDate timeIntervalSinceNow])];
    if (c.isSecure) [line appendString:@"; Secure"];
    if (c.isHTTPOnly) [line appendString:@"; HttpOnly"];
    return line;
}

static jobjectArray JNICALL execute0(JNIEnv *env, jclass cls, jstring jmethod, jstring jurl, jobjectArray jheaders,
                                     jbyteArray jbody, jlong timeoutMillis) {
    NSURL *url = [NSURL URLWithString:nsString(env, jurl)];
    if (!url) {
        (*env)->ThrowNew(env, (*env)->FindClass(env, "java/io/IOException"), "bad URL");
        return NULL;
    }
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.HTTPMethod = nsString(env, jmethod);
    request.timeoutInterval = MAX(1, timeoutMillis / 1000.0);
    request.HTTPShouldHandleCookies = NO;
    jsize count = (*env)->GetArrayLength(env, jheaders);
    for (jsize i = 0; i + 1 < count; i += 2) {
        jstring name = (*env)->GetObjectArrayElement(env, jheaders, i);
        jstring value = (*env)->GetObjectArrayElement(env, jheaders, i + 1);
        [request addValue:nsString(env, value) forHTTPHeaderField:nsString(env, name)];
        (*env)->DeleteLocalRef(env, name);
        (*env)->DeleteLocalRef(env, value);
    }
    if (jbody) {
        jsize n = (*env)->GetArrayLength(env, jbody);
        NSMutableData *body = [NSMutableData dataWithLength:n];
        (*env)->GetByteArrayRegion(env, jbody, 0, n, body.mutableBytes);
        request.HTTPBody = body;
    }

    __block NSData *data;
    __block NSHTTPURLResponse *response;
    __block NSError *error;
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    NSURLSessionDataTask *task = [session() dataTaskWithRequest:request
        completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) {
            data = d;
            response = (NSHTTPURLResponse *)r;
            error = e;
            dispatch_semaphore_signal(done);
        }];
    [task resume];
    dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
    if (!response || ![response isKindOfClass:[NSHTTPURLResponse class]]) {
        NSString *message = error.localizedDescription ?: @"no answer";
        (*env)->ThrowNew(env, (*env)->FindClass(env, "java/io/IOException"), message.UTF8String);
        return NULL;
    }

    NSMutableArray<NSString *> *pairs = [NSMutableArray array];
    [response.allHeaderFields enumerateKeysAndObjectsUsingBlock:^(NSString *name, NSString *value, BOOL *stop) {
        NSString *lower = name.lowercaseString;
        // URLSession already undid the encoding; the length is the compressed one.
        if ([lower isEqualToString:@"content-encoding"] || [lower isEqualToString:@"content-length"]) return;
        if ([lower isEqualToString:@"set-cookie"]) {
            for (NSHTTPCookie *c in [NSHTTPCookie cookiesWithResponseHeaderFields:@{@"Set-Cookie": value} forURL:url]) {
                [pairs addObject:@"Set-Cookie"];
                [pairs addObject:setCookieLine(c)];
            }
            return;
        }
        [pairs addObject:name];
        [pairs addObject:value];
    }];

    jclass objectClass = (*env)->FindClass(env, "java/lang/Object");
    jclass stringClass = (*env)->FindClass(env, "java/lang/String");
    jclass integerClass = (*env)->FindClass(env, "java/lang/Integer");
    jmethodID valueOf = (*env)->GetStaticMethodID(env, integerClass, "valueOf", "(I)Ljava/lang/Integer;");
    jobjectArray answer = (*env)->NewObjectArray(env, 4, objectClass, NULL);
    (*env)->SetObjectArrayElement(env, answer, 0,
        (*env)->CallStaticObjectMethod(env, integerClass, valueOf, (jint)response.statusCode));
    NSString *reason = [NSHTTPURLResponse localizedStringForStatusCode:response.statusCode];
    (*env)->SetObjectArrayElement(env, answer, 1, jString(env, reason.capitalizedString ?: @""));
    jobjectArray headers = (*env)->NewObjectArray(env, (jsize)pairs.count, stringClass, NULL);
    for (NSUInteger i = 0; i < pairs.count; i++) {
        jstring s = jString(env, pairs[i]);
        (*env)->SetObjectArrayElement(env, headers, (jsize)i, s);
        (*env)->DeleteLocalRef(env, s);
    }
    (*env)->SetObjectArrayElement(env, answer, 2, headers);
    jbyteArray body = (*env)->NewByteArray(env, (jsize)data.length);
    if (data.length) (*env)->SetByteArrayRegion(env, body, 0, (jsize)data.length, data.bytes);
    (*env)->SetObjectArrayElement(env, answer, 3, body);
    return answer;
}

// ExternalConverter.convert(byte[]): the cs3's bytes in, the jar's out (NULL when the app's converter could not). Runs on
// the calling Java thread, which blocks until the app's converter (a web view) is done; never the main thread.
static jbyteArray JNICALL convertExternal0(JNIEnv *env, jclass cls, jbyteArray input) {
    yorin_convert_fn fn = externalConverter;
    if (!fn || !input) return NULL;
    jsize n = (*env)->GetArrayLength(env, input);
    uint8_t *in = malloc(n ? n : 1);
    if (!in) return NULL;
    (*env)->GetByteArrayRegion(env, input, 0, n, (jbyte *)in);
    uint8_t *out = NULL;
    size_t outLength = 0;
    int status = fn(in, (size_t)n, &out, &outLength);
    free(in);
    if (status != 0 || !out) { free(out); return NULL; }
    jbyteArray result = (*env)->NewByteArray(env, (jsize)outLength);
    if (result) (*env)->SetByteArrayRegion(env, result, 0, (jsize)outLength, (const jbyte *)out);
    free(out);
    return result;
}

// Start

// Swift finds these with dlsym on the main executable (LocalExtensionJVM). Release builds dead-strip functions nothing
// references, which hid the VM from them; `used` keeps them and default visibility exports them.

YORIN_JVM_EXPORT char *yorin_jvm_start(const char *home, const char *classPath, const char *dataDir, const char *tmpDir,
                      const char *userAgent, int64_t heapMegabytes) {
    pthread_mutex_lock(&startLock);
    if (vm) { pthread_mutex_unlock(&startLock); return NULL; }
    // java.home defaults to <executable dir>/lib on iOS (the runtime bundled in Yorin Dev); a downloaded runtime
    // lives in Application Support, and the VM reads it from JAVA_HOME_IOS (tools/ios-runtime/openjdk-ios-zero.patch).
    if (home && *home) setenv("JAVA_HOME_IOS", home, 1); else unsetenv("JAVA_HOME_IOS");
    // The class path names every jar by its full path (about 80 jars with Yorin Server's CloudStream engine): sized
    // to fit, freed once the VM has copied its options.
    char *cp = NULL, heap[32], tmp[2048], user[2048], cpus[48];
    if (asprintf(&cp, "-Djava.class.path=%s", classPath ? classPath : "") < 0) {
        pthread_mutex_unlock(&startLock);
        return copy("could not build the class path");
    }
    snprintf(heap, sizeof heap, "-Xmx%lldm", (long long)(heapMegabytes > 0 ? heapMegabytes : 160));
    // The VM's own count of processors on iOS can be 1, which leaves extension conversion on one core: tell it how
    // many the device really has (6 on recent iPhones). Conversion uses up to 4 of them.
    long online = sysconf(_SC_NPROCESSORS_ONLN);
    snprintf(cpus, sizeof cpus, "-XX:ActiveProcessorCount=%ld", online > 0 ? online : 1);
    snprintf(tmp, sizeof tmp, "-Djava.io.tmpdir=%s", tmpDir);
    snprintf(user, sizeof user, "-Duser.home=%s", dataDir);
    JavaVMOption options[] = {
        {heap}, {cpus}, {"-XX:+UseSerialGC"}, {"-Xss2m"}, {"-Xrs"}, {cp}, {tmp}, {user},
        {"-Dfile.encoding=UTF-8"}, {"-Djava.awt.headless=true"},
        // The engine converts extensions with the app's converter first (ExternalConverter), when the app has one.
        {externalConverter ? "-Dyorin.externalConverter=true" : "-Dyorin.externalConverter=false"},
        // Extensions are Android dex converted to JVM classes; ART never runs the JVM verifier on them, and its type
        // inference rejects some correct converted code ("VerifyError: Bad type on operand stack", e.g. a class whose
        // constructor R8 removed). The JDK's own classes (boot loader) are still verified; app and extension classes
        // load as on Android.
        // YORIN_JVM_VERIFY=1 keeps it on (to compare).
        {"-XX:+UnlockDiagnosticVMOptions"},
        {getenv("YORIN_JVM_VERIFY") ? "-XX:+BytecodeVerificationRemote" : "-XX:-BytecodeVerificationRemote"},
    };
    JavaVMInitArgs args = {JNI_VERSION_21, sizeof options / sizeof *options, options, JNI_FALSE};
    JNIEnv *env;
    double t0 = now();
    jint r = JNI_CreateJavaVM(&vm, (void **)&env, &args);
    createMs = now() - t0;
    free(cp);
    // The VM installs its own handlers for SIGPIPE and SIGXFSZ. iOS sends SIGPIPE to the whole process when any
    // thread writes to a closed connection (the local engine server, a stream cut off mid-read), so it can land on
    // the main thread, and the Zero VM's handler then calls os::Posix::ucontext_get_pc, which Zero does not support:
    // the app aborts (crash reports 2026-12-18, JVM_handle_bsd_signal on the main thread). Ignored, the write just
    // fails with EPIPE, which Java and the app already handle. Nothing in the VM relies on either signal.
    signal(SIGPIPE, SIG_IGN);
    signal(SIGXFSZ, SIG_IGN);
    if (r != JNI_OK) {
        vm = NULL;
        pthread_mutex_unlock(&startLock);
        char *out;
        asprintf(&out, "JNI_CreateJavaVM failed (%d)", r);
        return out;
    }
    char *failure = NULL;
    jclass http = (*env)->FindClass(env, "app/yorin/extensionhost/ios/NativeHostHttp");
    JNINativeMethod natives[] = {{"execute0", "(Ljava/lang/String;Ljava/lang/String;[Ljava/lang/String;[BJ)[Ljava/lang/Object;", (void *)execute0}};
    jclass host = http ? (*env)->FindClass(env, "app/yorin/extensionhost/ios/IosHost") : NULL;
    if (!http || !host || (*env)->RegisterNatives(env, http, natives, 1) != 0) {
        failure = describe(env);
    } else {
        hostClass = (*env)->NewGlobalRef(env, host);
        callMethod = (*env)->GetStaticMethodID(env, host, "call", "(Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;");
        jmethodID start = (*env)->GetStaticMethodID(env, host, "start", "(Ljava/lang/String;Ljava/lang/String;)V");
        double t1 = now();
        (*env)->CallStaticVoidMethod(env, host, start, (*env)->NewStringUTF(env, dataDir),
                                     (*env)->NewStringUTF(env, userAgent ? userAgent : ""));
        hostMs = now() - t1;
        if ((*env)->ExceptionCheck(env)) failure = describe(env);
    }
    if (!failure && externalConverter) {
        // Only the engine's classes have it (a downloaded runtime may be older): then the engine converts by itself.
        jclass external = (*env)->FindClass(env, "app/yorin/extensionhost/ExternalConverter");
        JNINativeMethod method = {"convert", "([B)[B", (void *)convertExternal0};
        if (!external || (*env)->RegisterNatives(env, external, &method, 1) != 0) {
            (*env)->ExceptionClear(env);
            fprintf(stderr, "WASMCONV the engine has no ExternalConverter; not registered\n");
        } else {
            fprintf(stderr, "WASMCONV registered ExternalConverter.convert\n");
        }
        fflush(stderr);
    }
    // The creating thread stays attached (it is the VM's main thread); calls run on threads of their own.
    pthread_mutex_unlock(&startLock);
    return failure;
}

// Calls

typedef struct { const char *method, *json; char *answer; } Call;

static void *runCall(void *arg) {
    Call *call = arg;
    JNIEnv *env;
    JavaVMAttachArgs attach = {JNI_VERSION_21, "extension-call", NULL};
    if ((*vm)->AttachCurrentThreadAsDaemon(vm, (void **)&env, &attach) != JNI_OK) {
        call->answer = copy("{\"error\":{\"code\":\"failed\",\"message\":\"could not attach to the VM\"}}");
        return NULL;
    }
    // Java's "modified UTF-8" differs from UTF-8 for emoji: go through NSString both ways.
    jstring method = jString(env, @(call->method));
    jstring json = jString(env, [NSString stringWithUTF8String:call->json] ?: @"{}");
    jstring answer = (*env)->CallStaticObjectMethod(env, hostClass, callMethod, method, json);
    if ((*env)->ExceptionCheck(env) || !answer) {
        char *error = describe(env);
        NSDictionary *wrapped = @{@"error": @{@"code": @"failed", @"message": @(error)}};
        free(error);
        NSData *data = [NSJSONSerialization dataWithJSONObject:wrapped options:0 error:nil];
        call->answer = copy([[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding].UTF8String);
    } else {
        call->answer = copy(nsString(env, answer).UTF8String);
    }
    (*vm)->DetachCurrentThread(vm);
    return NULL;
}

YORIN_JVM_EXPORT char *yorin_jvm_call(const char *method, const char *json) {
    if (!vm || !callMethod) return copy("{\"error\":{\"code\":\"notStarted\",\"message\":\"the extension host is not running\"}}");
    Call call = {method, json, NULL};
    pthread_attr_t attr;
    pthread_attr_init(&attr);
    // The interpreter (Zero) uses the native stack for every Java frame: give calls room.
    pthread_attr_setstacksize(&attr, 16 << 20);
    pthread_t thread;
    if (pthread_create(&thread, &attr, runCall, &call) != 0) {
        pthread_attr_destroy(&attr);
        return copy("{\"error\":{\"code\":\"failed\",\"message\":\"could not start a thread\"}}");
    }
    pthread_attr_destroy(&attr);
    pthread_join(thread, NULL);
    return call.answer;
}

typedef struct { const char *cls; int argc; const char **argv; int status; } Main;

static void *runMain(void *arg) {
    Main *m = arg;
    JNIEnv *env;
    if ((*vm)->AttachCurrentThread(vm, (void **)&env, NULL) != JNI_OK) { m->status = 1; return NULL; }
    jclass cls = (*env)->FindClass(env, m->cls);
    jmethodID main = cls ? (*env)->GetStaticMethodID(env, cls, "main", "([Ljava/lang/String;)V") : NULL;
    if (!main) { (*env)->ExceptionDescribe(env); m->status = 2; (*vm)->DetachCurrentThread(vm); return NULL; }
    jobjectArray args = (*env)->NewObjectArray(env, m->argc, (*env)->FindClass(env, "java/lang/String"), NULL);
    for (int i = 0; i < m->argc; i++) (*env)->SetObjectArrayElement(env, args, i, (*env)->NewStringUTF(env, m->argv[i]));
    (*env)->CallStaticVoidMethod(env, cls, main, args);
    if ((*env)->ExceptionCheck(env)) { (*env)->ExceptionDescribe(env); m->status = 3; }
    (*vm)->DetachCurrentThread(vm);
    return NULL;
}

YORIN_JVM_EXPORT int yorin_jvm_run_main(const char *cls, int argc, const char **argv) {
    if (!vm) return -1;
    Main m = {cls, argc, argv, 0};
    pthread_attr_t attr;
    pthread_attr_init(&attr);
    pthread_attr_setstacksize(&attr, 16 << 20);
    pthread_t thread;
    pthread_create(&thread, &attr, runMain, &m);
    pthread_attr_destroy(&attr);
    pthread_join(thread, NULL);
    return m.status;
}

YORIN_JVM_EXPORT double yorin_jvm_create_ms(void) { return createMs; }
YORIN_JVM_EXPORT double yorin_jvm_host_ms(void) { return hostMs; }

#endif
