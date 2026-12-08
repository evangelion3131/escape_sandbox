//
//  worse_query.h
//  worse_query
//
//  Created by Taj C on 8/20/26.
//
/*
     worse_query - A sandbox escape PoC for iOS 26 and 27, again.
     Copyright (C) 2026 Taj C (forcequit)

     This program is free software: you can redistribute it and/or modify
     it under the terms of the GNU General Public License as published by
     the Free Software Foundation, either version 3 of the License, or
     (at your option) any later version.

     This program is distributed in the hope that it will be useful,
     but WITHOUT ANY WARRANTY; without even the implied warranty of
     MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
     GNU General Public License for more details.

     You should have received a copy of the GNU General Public License
     along with this program.  If not, see <https://www.gnu.org/licenses/>.
*/

#ifndef worse_query_h
#define worse_query_h

#include <stdint.h>
#include <stdbool.h>

// Returns the App Group identifier this app was signed with (read from entitlements at runtime).
// Returns NULL if no App Group entitlement found.
const char *worse_query_app_group(void);

// Resolves a container folder (its UUID name) to the container-manager
// identifier (the App Group id or bundle id). Tries the identifier xattr on
// the folder, then a container-manager enumeration that needs no file
// permission. The metadata plist is usually root-only and is not used here.
// Returns a malloc'd C string the caller must free(), or NULL.
const char *worse_query_label_for_path(const char *path);

// Diagnostics: number of container path -> identifier pairs the containermanager
// enumeration produced. 0 means enumeration is denied here.
uint64_t worse_query_container_map_count(void);

// Suppress the C-level log (NSLog + stdout) while resolving many labels.
void worse_query_set_quiet(int quiet);

// Main query function - uses the app's own App Group automatically.
// target: path to escape to
// alt_flags: ignored (matrix covers both)
// create_dir: if true, don't require target to exist
int64_t worse_query(const char *target, bool alt_flags, bool create_dir);

void worse_query_release(int64_t handle);

#endif /* worse_query_h */
