// Standalone test for Patcher/unzip.cpp (Linux/macOS): unzip_test <zip> <dest>
#include "../Patcher/unzip.h"
#include <cstdio>
int main(int argc, char **argv) {
    if (argc != 3) { fprintf(stderr, "usage: unzip_test <zip> <dest>\n"); return 2; }
    std::string error;
    if (!encore_unzip(argv[1], argv[2], error, [](const std::string &s) { printf("%s\n", s.c_str()); })) {
        fprintf(stderr, "FAIL: %s\n", error.c_str());
        return 1;
    }
    printf("OK\n");
    return 0;
}
