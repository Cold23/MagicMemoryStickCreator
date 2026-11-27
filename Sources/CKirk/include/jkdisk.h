#ifndef JKDISK_H
#define JKDISK_H

#include <stdint.h>

/// Sector size and count of an open disk device. Returns 0, or -1 with errno set.
int jk_disk_geometry(int fd, uint32_t *block_size, uint64_t *block_count);

/// Receives one file descriptor sent with SCM_RIGHTS (as `authopen -stdoutpipe` does).
/// Returns the descriptor, or -1 if the sender closed the socket without sending one.
int jk_receive_fd(int sock);

#endif
