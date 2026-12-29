// Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

#include <CoreServices/CoreServices.h>
#include <stdio.h>

// Finder stores the volume ID and the file ID of its background in a classic
// alias record. Create it on the mounted image, after writing the final TIFF.
int main(int argc, char **argv) {
    FSRef file;
    AliasHandle alias;
    if (argc != 2 || FSPathMakeRef((const UInt8 *)argv[1], &file, NULL) != noErr ||
        FSNewAlias(NULL, &file, &alias) != noErr) return 1;
    Size size = GetAliasSize(alias);
    int ok = size > 0 && fwrite(*alias, 1, size, stdout) == (size_t)size;
    DisposeHandle((Handle)alias);
    return ok ? 0 : 1;
}
