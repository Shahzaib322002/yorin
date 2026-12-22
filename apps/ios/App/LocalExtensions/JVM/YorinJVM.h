// The in-process Java VM for Mihon extensions (docs/ios-on-device-extensions.md). Compiled into Yorin Dev only: the
// dev build defines YORIN_JVM and links the runtime's static libraries (tools/ios-dev-device.sh); every other build
// compiles this file empty, and Swift finds the functions with dlsym (LocalExtensionJVM.swift).
#pragma once
#include <stddef.h>
#include <stdint.h>

/// Starts the VM and the extension host once. `home` is the runtime's java.home (NULL or empty: the bundled one,
/// `<executable dir>/lib`), `classPath` the host's jars joined by
/// ':', `dataDir` where the host keeps APKs and jars. Returns NULL, or an error the caller frees.
char *yorin_jvm_start(const char *home, const char *classPath, const char *dataDir, const char *tmpDir,
                      const char *userAgent, int64_t heapMegabytes);

/// `ExtensionHost.call(method, json)` on a thread of its own with a large stack; the answer (UTF-8 JSON) is the
/// caller's to free. Blocks: call it off the main thread.
char *yorin_jvm_call(const char *method, const char *json);

/// Runs `cls.main(argv)` (slashes in the class name) on a thread with a large stack; 0 when it returned normally.
int yorin_jvm_run_main(const char *cls, int argc, const char **argv);

/// Milliseconds JNI_CreateJavaVM took, and the host's start after it; -1 before the start.
double yorin_jvm_create_ms(void);
double yorin_jvm_host_ms(void);

/// The converter the app offers the engine (Yorin Dev's WebAssembly one): `in` is a .cs3, the jar goes to `*out`
/// (malloc'd, the caller frees) and its size to `*outLength`; 0 when it worked. Blocks the calling thread. Set it
/// before `yorin_jvm_start`; the engine then tries it first and falls back to its own converter.
typedef int (*yorin_convert_fn)(const uint8_t *in, size_t inLength, uint8_t **out, size_t *outLength);
void yorin_jvm_set_converter(yorin_convert_fn fn);
