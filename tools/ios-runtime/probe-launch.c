#include <jni.h>
#include <stdio.h>
#include <time.h>
static double now(void){struct timespec t; clock_gettime(CLOCK_MONOTONIC,&t); return t.tv_sec*1e3+t.tv_nsec/1e6;}
int main(int argc, char **argv) {
  char cp[2048]; snprintf(cp, sizeof cp, "-Djava.class.path=%s", argc > 1 ? argv[1] : "app");
  JavaVMOption o[] = {{"-Xmx160m"}, {"-XX:+UseSerialGC"}, {"-Xss1m"}, {cp}};
  JavaVMInitArgs a = {JNI_VERSION_21, 4, o, JNI_FALSE}; JavaVM *vm; JNIEnv *env;
  double t0 = now(); int r = JNI_CreateJavaVM(&vm, (void **)&env, &a); double t1 = now();
  printf("JNI_CreateJavaVM %d in %.0f ms\n", r, t1 - t0); if (r) return 1;
  jclass c = (*env)->FindClass(env, argc > 2 ? argv[2] : "Hello"); if (!c) { (*env)->ExceptionDescribe(env); return 2; }
  jmethodID mm = (*env)->GetStaticMethodID(env, c, "main", "([Ljava/lang/String;)V");
  jobjectArray args = (*env)->NewObjectArray(env, 0, (*env)->FindClass(env, "java/lang/String"), NULL);
  (*env)->CallStaticVoidMethod(env, c, mm, args); if ((*env)->ExceptionCheck(env)) (*env)->ExceptionDescribe(env);
  printf("total %.0f ms\n", now() - t0); return 0;
}
