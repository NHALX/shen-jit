#include "vm.h"

int main(int argc, char **argv)
{
    int compile, foreign;
    VM *vm = image_load("build/shen-jit.img", 4096, 1024, &compile, &foreign);
    if (!vm)
        return 1;
    for (int i = 0; i < (argc == 2 ? 500 : 0); ++i)
        if (!vm_collect(vm, 0))
            return 2;
    vm_destroy(vm);
    return 0;
}
