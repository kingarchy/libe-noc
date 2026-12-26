#include "NetworkCounters.h"

#include <sys/types.h>
#include <sys/socket.h>
#include <sys/sysctl.h>
#include <net/if.h>
#include <net/if_dl.h>
#include <net/route.h>
#include <errno.h>
#include <stddef.h>
#include <stdlib.h>
#include <string.h>

static int parse_snapshot(const unsigned char *cursor, size_t remaining,
                          void *context, NocCounterVisitor visit) {
    // Darwin routing messages share a length, version and type prefix. Only
    // RTM_IFINFO2 carries the 64-bit counters, and entries can be unaligned.
    const size_t prefix = offsetof(struct if_msghdr2, ifm_type) + 1;
    while (remaining > 0) {
        if (remaining < prefix) return EPROTO;
        uint16_t length;
        memcpy(&length, cursor, sizeof(length));
        if (length < prefix || length > remaining) return EPROTO;

        const unsigned char *message = cursor;
        cursor += length;
        remaining -= length;
        if (message[offsetof(struct if_msghdr2, ifm_type)] != RTM_IFINFO2) continue;

        struct if_msghdr2 info;
        if (length < sizeof(info)) return EPROTO;
        memcpy(&info, message, sizeof(info));
        if (info.ifm_version != RTM_VERSION) return EPROTO;
        if (!(info.ifm_flags & IFF_UP) || (info.ifm_flags & IFF_LOOPBACK)) continue;

        if (!(info.ifm_addrs & RTA_IFP)) continue;
        const unsigned char *link = message + sizeof(info);
        size_t available = length - sizeof(info);
        // XNU emits sockaddr records in bit order, padded to four bytes even
        // on 64-bit hosts. Skip any records preceding the interface name.
        for (int bit = 1; bit < RTA_IFP; bit <<= 1) {
            if (!(info.ifm_addrs & bit)) continue;
            if (!available) return EPROTO;
            size_t span = link[0] ? (link[0] + 3u) & ~3u : 4u;
            if (span > available) return EPROTO;
            link += span;
            available -= span;
        }

        // Only copy the name, never the hardware address that may follow it.
        const size_t offset = offsetof(struct sockaddr_dl, sdl_data);
        if (available < offset) return EPROTO;
        size_t size = link[offsetof(struct sockaddr_dl, sdl_len)];
        size_t count = link[offsetof(struct sockaddr_dl, sdl_nlen)];
        if (size > available || size < offset + count || count >= IFNAMSIZ) return EPROTO;
        if (link[offsetof(struct sockaddr_dl, sdl_family)] != AF_LINK || !count) continue;

        char name[IFNAMSIZ];
        memcpy(name, link + offset, count);
        name[count] = '\0';
        visit(context, name, info.ifm_index, info.ifm_data.ifi_ibytes, info.ifm_data.ifi_obytes,
              info.ifm_data.ifi_baudrate);
    }
    return 0;
}

int noc_read_counters(void *context, NocCounterVisitor visit) {
    if (!visit) return EINVAL;
    int mib[] = {CTL_NET, PF_ROUTE, 0, AF_LINK, NET_RT_IFLIST2, 0};
    // A VPN or adapter may appear between the size query and the actual read.
    for (int attempt = 0; attempt < 3; ++attempt) {
        size_t size = 0;
        if (sysctl(mib, 6, NULL, &size, NULL, 0) < 0) {
            if (errno == ENOBUFS) continue;
            return errno;
        }
        if (!size) return 0;
        unsigned char *buffer = malloc(size);
        if (!buffer) return ENOMEM;
        if (sysctl(mib, 6, buffer, &size, NULL, 0) == 0) {
            int result = parse_snapshot(buffer, size, context, visit);
            free(buffer);
            return result;
        }
        int error = errno;
        free(buffer);
        if (error != ENOMEM && error != ENOBUFS) return error;
    }
    return ENOBUFS;
}
