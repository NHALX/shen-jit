#ifndef SJ_STARTUP_H
#define SJ_STARTUP_H

#include "vm.h"

/* The executable or library path must outlive the VM. */
VM *sj_start(const char *image, const char *self);
bool sj_set_stress(VM *vm);
const char *sj_path_setting(const char *name);
bool sj_push_string(VM *vm, V *slot, const char *text, size_t len);

#endif
