#include <stdint.h>
#include <stdio.h>
#include <assert.h>

typedef uintptr_t word;
typedef word (*unary)(word);
typedef word (*binary)(word, word);
typedef word (*six)(word, word, word, word, word, word);

static word last(word a, word b, word c, word d, word e, word f)
{
    return f;
}

static void check(unary callback, unary next, unary alloc, binary add, six sum)
{
    assert(callback && next && alloc && add && sum);
    assert(callback((word)last) == 6);
    assert(next(0) == 3 && next(0) == 4);
    assert(alloc(4096) == 42);
    assert(add(UINTPTR_MAX, 2) == 1);
    assert(sum(1, 2, 3, 4, 5, 6) == 21);
}

#ifdef LINKED
extern word test_callback(word), test_next(word), test_alloc(word), test_add(word, word);
extern word test(word, word, word, word, word, word);
int main(void) { check(test_callback, test_next, test_alloc, test_add, test); }
#else
#ifdef _WIN32
#include <windows.h>
#define lookup(name) GetProcAddress(lib, name)
#else
#include <dlfcn.h>
#define lookup(name) dlsym(lib, name)
#endif
int main(int argc, char **argv)
{
    assert(argc == 2);
    for (int i = 0; i < 20; ++i) {
#ifdef _WIN32
        HMODULE lib = LoadLibraryA(argv[1]);
#else
        void *lib = dlopen(argv[1], RTLD_LOCAL | RTLD_NOW);
        if (!lib) fprintf(stderr, "%s\n", dlerror());
#endif
        assert(lib && !lookup("math.sum") && !lookup("absent"));
        check((unary)lookup("test_callback"), (unary)lookup("test_next"), (unary)lookup("test_alloc"),
              (binary)lookup("test_add"), (six)lookup("test"));
#ifdef _WIN32
        assert(FreeLibrary(lib));
#else
        assert(dlclose(lib) == 0);
#endif
    }
}
#endif
