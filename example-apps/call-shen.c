/* Call a definition saved in an external image. See docs/ffi.md for the build commands. */
#include "shen-jit.h"
#include <inttypes.h>
#include <stdio.h>

int main(int argc, char **argv)
{
    if (argc != 2) {
        fprintf(stderr, "usage: call-shen IMAGE\n");
        return 1;
    }
    shen_vm *vm = shen_jit_open(argv[1]);
    if (!vm || (*vm)->version != SHEN_API_VERSION) {
        fprintf(stderr, "Cannot open %s with this Shen/JIT build and C API\n", argv[1]);
        shen_jit_close(vm);
        return 1;
    }

    shen_value args[] = {shen_make_fixnum(6), shen_make_fixnum(7)};
    shen_value result = shen_jit_call(vm, "multiply", 2, args);
    int ok = shen_is_fixnum(result);
    if (result == SHEN_ERROR) {
        char message[256];
        shen_value error = shen_exception_message(vm);
        if (error != SHEN_NONE && error != SHEN_ERROR &&
            shen_string_copy(vm, error, message, sizeof message) >= 0)
            fprintf(stderr, "%s\n", message);
        else
            fprintf(stderr, "Shen call failed\n");
    } else if (ok) {
        printf("%" PRId64 "\n", shen_fixnum(result));
    } else {
        fprintf(stderr, "Expected an integer from multiply\n");
    }
    shen_jit_close(vm);
    return ok ? 0 : 1;
}
