#include <dlfcn.h>
#include <stdio.h>

int main(int argc, char **argv) {
    if (argc != 2) {
        return 2;
    }
    void *handle = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
    if (!handle) {
        fputs(dlerror(), stderr);
        return 2;
    }
    unsigned (*version)(void) = (unsigned (*)(void))dlsym(handle, "avutil_version");
    if (!version) {
        fputs(dlerror(), stderr);
        dlclose(handle);
        return 2;
    }
    printf("%u\n", version());
    dlclose(handle);
    return 0;
}
