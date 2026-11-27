#include <errno.h>
#include <string.h>
#include <sys/disk.h>
#include <sys/ioctl.h>
#include <sys/socket.h>
#include <sys/uio.h>

#include "include/jkdisk.h"

int jk_disk_geometry(int fd, uint32_t *block_size, uint64_t *block_count) {
	if (ioctl(fd, DKIOCGETBLOCKSIZE, block_size) != 0) return -1;
	if (ioctl(fd, DKIOCGETBLOCKCOUNT, block_count) != 0) return -1;
	return 0;
}

int jk_receive_fd(int sock) {
	char data[256];
	struct iovec iov = { data, sizeof(data) };
	union {
		struct cmsghdr align;
		char buf[CMSG_SPACE(sizeof(int))];
	} control;
	struct msghdr msg;
	memset(&msg, 0, sizeof(msg));
	msg.msg_iov = &iov;
	msg.msg_iovlen = 1;
	msg.msg_control = control.buf;
	msg.msg_controllen = sizeof(control.buf);

	ssize_t n;
	do {
		n = recvmsg(sock, &msg, 0);
	} while (n < 0 && errno == EINTR);
	if (n <= 0) return -1;

	for (struct cmsghdr *c = CMSG_FIRSTHDR(&msg); c != NULL; c = CMSG_NXTHDR(&msg, c)) {
		if (c->cmsg_level == SOL_SOCKET && c->cmsg_type == SCM_RIGHTS) {
			int fd;
			memcpy(&fd, CMSG_DATA(c), sizeof(fd));
			return fd;
		}
	}
	return -1;
}
