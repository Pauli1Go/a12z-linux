// a12z-dmlinear: map the APFS-hosted root image file as /dev/mapper/<name>.
//
// The Linux root lives in the file a12z-root.img on the unencrypted APFS
// volume "Linux" in the iPadOS container. macOS dumped its physical extents
// (F_LOG2PHYS_EXT, see mkextentfile); this tool builds a dm-linear table over
// exactly those ranges of the NVMe namespace, so Linux never writes through
// APFS and never touches anything outside the file -- provided the extent
// list still describes the file. Everything below exists to refuse a list
// that does not.
//
// The kernel has no CONFIG_DM_INIT and the initramfs has no dmsetup, so the
// DM ioctls are issued here directly. Statically linked for the busybox
// initramfs.
//
//   a12z-dmlinear <name> <disk> <extents> [<base>[:<size>] ...]
//
// <extents> is a text file. Lines (any order, other lines are ignored):
//
//   store <bytes>              size of the device the F_LOG2PHYS_EXT offsets
//                              are relative to (the APFS physical store as
//                              macOS saw it: the partition, or the whole
//                              disk). Required.
//   ext4 <uuid> [blocks]       identity of the ext4 filesystem in the image:
//                              s_uuid as 32 hex digits (dashes allowed), required,
//                              and optionally s_blocks_count. Leave the count
//                              out when the filesystem is grown after install;
//                              it must fit the mapped length in any case.
//   ext <file_off> <len> <dev_off>
//                              one extent, bytes, 4 KiB aligned, in file
//                              order without gaps, as printed by mkextentfile.
//
// Each candidate <base> (bytes, default 0) is the start of the physical store
// on <disk>; <size> is the size of that partition (default: the rest of the
// disk). A candidate is accepted only if all of these hold:
//   - the store fits: store <= size and base + size <= disk size; every
//     extent lies inside [0, store) and no two extents overlap (checked once
//     at load);
//   - no 4 KiB marker "A12Z-EXT <file_off>\n" (written by mkextentfile at
//     every GiB of the file) is found at the wrong place: a marker for a
//     different offset rules the base out; markers the filesystem has
//     overwritten since are no evidence either way;
//   - the primary ext4 superblock read through the map has the magic, the
//     recorded UUID and the recorded block count, and the filesystem fits
//     into the mapped length;
//   - every backup superblock that ext4 places inside the filesystem, read
//     through the map, has the magic and the recorded UUID. These sit in
//     different parts of the image, so they check extents beyond the first.
// The first candidate that passes wins.
//
// Remaining risk: extents that hold neither a marker nor a backup superblock
// are not read before mapping. If the file was changed from the APFS side
// after the extents were dumped (copy-on-write moves the changed blocks) and
// the moved blocks avoided every checked location, the stale map passes.
// Never modify a12z-root.img from iPadOS/macOS without dumping the extents
// again.
//
// Exit 0 and print "base <n> extents <n> sectors <n>" on success.
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <linux/dm-ioctl.h>
#include <linux/fs.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <unistd.h>

#define GIB (1024ULL * 1024 * 1024)
#define MAXEXT 65536
#define PARAMS_MAX 96		/* bytes reserved for each target's parameter string */
#define MAX_BACKUPS 4096	/* backup superblocks checked at most */

struct ext { uint64_t foff, len, doff; };
static struct ext ex[MAXEXT];
static int nex;
static uint64_t total;		/* mapped length, sum of all extents */
static uint64_t store;		/* "store" line */
static int have_store, have_ext4;
static unsigned char want_uuid[16];
static uint64_t want_blocks;

static int parse_uuid(const char *s, unsigned char *out) {
    int n = 0;
    for (; *s && n < 32; s++) {
        int v;
        if (*s == '-') continue;
        if (*s >= '0' && *s <= '9') v = *s - '0';
        else if (*s >= 'a' && *s <= 'f') v = *s - 'a' + 10;
        else if (*s >= 'A' && *s <= 'F') v = *s - 'A' + 10;
        else return -1;
        if (n % 2) out[n / 2] |= v; else out[n / 2] = v << 4;
        n++;
    }
    return (n == 32 && !*s) ? 0 : -1;
}

static int cmp_doff(const void *a, const void *b) {
    const struct ext *x = *(const struct ext * const *)a, *y = *(const struct ext * const *)b;
    return x->doff < y->doff ? -1 : x->doff > y->doff;
}

static int load(const char *path) {
    FILE *f = fopen(path, "r");
    if (!f) { perror(path); return -1; }
    char line[256];
    uint64_t want = 0;
    while (fgets(line, sizeof line, f)) {
        unsigned long long a, b, c;
        char u[64];
        if (sscanf(line, "store %llu", &a) == 1) { store = a; have_store = 1; continue; }
        a = 0;
        if (sscanf(line, "ext4 %63s %llu", u, &a) >= 1) {
            if (parse_uuid(u, want_uuid)) { fprintf(stderr, "bad ext4 uuid %s\n", u); fclose(f); return -1; }
            want_blocks = a; have_ext4 = 1; continue;
        }
        if (!strncmp(line, "ext4", 4) || !strncmp(line, "store", 5)) {
            fprintf(stderr, "malformed line: %s", line); fclose(f); return -1;
        }
        if (sscanf(line, "ext %llu %llu %llu", &a, &b, &c) != 3) continue;
        if (nex == MAXEXT) { fprintf(stderr, "too many extents\n"); fclose(f); return -1; }
        if (a != want) { fprintf(stderr, "gap at file offset %llu\n", a); fclose(f); return -1; }
        if (a % 4096 || b % 4096 || c % 4096) { fprintf(stderr, "unaligned extent %llu\n", a); fclose(f); return -1; }
        if (!b || b > UINT64_MAX - a || b > UINT64_MAX - c) {
            fprintf(stderr, "bad extent length at file offset %llu\n", a); fclose(f); return -1;
        }
        ex[nex++] = (struct ext){ a, b, c };
        want = a + b;
    }
    fclose(f);
    total = want;
    if (!nex) { fprintf(stderr, "no extents\n"); return -1; }
    if (!have_store) { fprintf(stderr, "no 'store <bytes>' line: cannot bound the extents\n"); return -1; }
    if (!have_ext4) { fprintf(stderr, "no 'ext4 <uuid> <blocks>' line: cannot identify the image\n"); return -1; }

    // every extent inside the store, no two extents on the same bytes
    static const struct ext *by_doff[MAXEXT];
    for (int i = 0; i < nex; i++) {
        if (ex[i].doff + ex[i].len > store) {
            fprintf(stderr, "extent at file offset %llu ends past the store (%llu)\n",
                    (unsigned long long)ex[i].foff, (unsigned long long)store);
            return -1;
        }
        by_doff[i] = &ex[i];
    }
    qsort(by_doff, nex, sizeof by_doff[0], cmp_doff);
    for (int i = 1; i < nex; i++) {
        if (by_doff[i - 1]->doff + by_doff[i - 1]->len > by_doff[i]->doff) {
            fprintf(stderr, "extents at file offsets %llu and %llu overlap on the device\n",
                    (unsigned long long)by_doff[i - 1]->foff, (unsigned long long)by_doff[i]->foff);
            return -1;
        }
    }
    return 0;
}

/* read <n> bytes at file offset <foff> through the map; -1 if unmapped or split */
static int map_read(int fd, uint64_t base, uint64_t foff, void *buf, size_t n) {
    for (int i = 0; i < nex; i++) {
        if (foff < ex[i].foff || foff - ex[i].foff >= ex[i].len) continue;
        if (foff - ex[i].foff + n > ex[i].len) return -1;
        uint64_t d = base + ex[i].doff + (foff - ex[i].foff);
        return pread(fd, buf, n, d) == (ssize_t)n ? 0 : -1;
    }
    return -1;
}

static uint32_t le32(const unsigned char *p) { return p[0] | p[1] << 8 | p[2] << 16 | (uint32_t)p[3] << 24; }
static uint16_t le16(const unsigned char *p) { return p[0] | p[1] << 8; }

static int is_pow(uint64_t g, uint64_t b) {
    while (g > 1 && g % b == 0) g /= b;
    return g == 1;
}

/* ext4 identity through the map: 1 plus the backups checked, -1 on any mismatch */
static int check_ext4(int fd, uint64_t base, int verbose) {
    unsigned char sb[1024];
    if (map_read(fd, base, 1024, sb, sizeof sb)) return -1;
    if (le16(sb + 0x38) != 0xef53) {
        if (verbose) fprintf(stderr, "base %llu: no ext4 superblock\n", (unsigned long long)base);
        return -1;
    }
    uint32_t log_bs = le32(sb + 0x18), first = le32(sb + 0x14), bpg = le32(sb + 0x20);
    uint32_t compat = le32(sb + 0x5c), incompat = le32(sb + 0x60), ro_compat = le32(sb + 0x64);
    uint64_t blocks = le32(sb + 0x04);
    if (incompat & 0x80) blocks |= (uint64_t)le32(sb + 0x150) << 32;	/* 64BIT */
    if (memcmp(sb + 0x68, want_uuid, 16) || (want_blocks && blocks != want_blocks)) {
        if (verbose) fprintf(stderr, "base %llu: ext4 superblock is not the recorded image "
                             "(uuid or block count differ)\n", (unsigned long long)base);
        return -1;
    }
    if (log_bs > 6 || !bpg || first >= blocks) {
        if (verbose) fprintf(stderr, "base %llu: implausible ext4 geometry\n", (unsigned long long)base);
        return -1;
    }
    uint64_t bs = 1024ULL << log_bs;
    if (blocks > total / bs) {
        if (verbose) fprintf(stderr, "base %llu: filesystem larger than the mapping\n",
                             (unsigned long long)base);
        return -1;
    }

    // backup superblocks: groups 1 and powers of 3, 5, 7 (sparse_super), the two
    // groups in s_backup_bgs (sparse_super2), or every group
    uint64_t groups = (blocks - first + bpg - 1) / bpg;
    int checked = 0;
    for (uint64_t g = 1; g < groups && checked < MAX_BACKUPS; g++) {
        int backup;
        if (compat & 0x200)
            backup = g == le32(sb + 0x24c) || g == le32(sb + 0x250);
        else if (ro_compat & 0x1)
            backup = g == 1 || is_pow(g, 3) || is_pow(g, 5) || is_pow(g, 7);
        else
            backup = 1;
        if (!backup) continue;
        unsigned char b[1024];
        uint64_t off = (first + g * bpg) * bs;
        if (map_read(fd, base, off, b, sizeof b)) return -1;
        if (le16(b + 0x38) != 0xef53 || memcmp(b + 0x68, want_uuid, 16)) {
            if (verbose) fprintf(stderr, "base %llu: backup superblock of group %llu missing\n",
                                 (unsigned long long)base, (unsigned long long)g);
            return -1;
        }
        checked++;
    }
    if (verbose) fprintf(stderr, "base %llu: ext4 identity ok, %d backup superblocks ok\n",
                         (unsigned long long)base, checked);
    return 1 + checked;
}

/* > 0 if the base passes every check, -1 if anything rules it out */
static int check(int fd, uint64_t base, uint64_t size, uint64_t disk, int verbose) {
    char blk[4096], exp[64];
    int hit = 0, absent = 0;
    if (base > disk || size > disk - base || store > size) {
        if (verbose) fprintf(stderr, "base %llu: store of %llu bytes does not fit (size %llu, disk %llu)\n",
                             (unsigned long long)base, (unsigned long long)store,
                             (unsigned long long)size, (unsigned long long)disk);
        return -1;
    }
    for (int i = 0; i < nex; i++) {
        // markers sit at every GiB boundary of the file
        uint64_t m = (ex[i].foff + GIB - 1) / GIB * GIB;
        for (; m < ex[i].foff + ex[i].len; m += GIB) {
            uint64_t d = base + ex[i].doff + (m - ex[i].foff);
            if (pread(fd, blk, sizeof blk, d) != (ssize_t)sizeof blk) return -1;
            int n = snprintf(exp, sizeof exp, "A12Z-EXT %llu\n", (unsigned long long)m);
            if (!memcmp(blk, exp, n)) { hit++; continue; }
            if (!memcmp(blk, "A12Z-EXT ", 9)) {
                // a marker for another offset: wrong mapping
                if (verbose) fprintf(stderr, "base %llu: wrong marker at file %llu\n",
                                     (unsigned long long)base, (unsigned long long)m);
                return -1;
            }
            absent++; // overwritten by the filesystem: no evidence either way
        }
    }
    if (verbose) fprintf(stderr, "base %llu: %d markers match, %d overwritten\n",
                         (unsigned long long)base, hit, absent);
    int id = check_ext4(fd, base, verbose);
    if (id < 0) return -1;
    return hit + id;
}

static int parse_u64(const char *s, char **end, uint64_t *v) {
    errno = 0;
    unsigned long long x = strtoull(s, end, 0);
    if (errno || *end == s || *s == '-') return -1;
    *v = x;
    return 0;
}

int main(int argc, char **argv) {
    if (argc < 4) {
        fprintf(stderr, "usage: %s <name> <disk> <extents> [<base>[:<size>] ...]\n", argv[0]);
        return 2;
    }
    const char *name = argv[1], *disk = argv[2];
    if (strlen(disk) > PARAMS_MAX - 24) { fprintf(stderr, "disk path too long\n"); return 2; }
    if (load(argv[3])) return 1;
    int fd = open(disk, O_RDONLY);
    if (fd < 0) { perror(disk); return 1; }
    uint64_t disksize;
    if (ioctl(fd, BLKGETSIZE64, &disksize) < 0) { perror("BLKGETSIZE64"); close(fd); return 1; }
    uint64_t base = UINT64_MAX;
    int ncand = argc > 4 ? argc - 4 : 1;
    for (int c = 0; c < ncand; c++) {
        uint64_t b = 0, size;
        if (argc > 4) {
            char *end;
            if (parse_u64(argv[4 + c], &end, &b)) {
                fprintf(stderr, "bad base %s\n", argv[4 + c]);
                continue;
            }
            if (*end == ':') {
                const char *s = end + 1;
                if (parse_u64(s, &end, &size) || *end) {
                    fprintf(stderr, "bad base %s\n", argv[4 + c]);
                    continue;
                }
            } else if (*end) {
                fprintf(stderr, "bad base %s\n", argv[4 + c]);
                continue;
            } else {
                size = b <= disksize ? disksize - b : 0;
            }
        } else {
            size = disksize;
        }
        if (check(fd, b, size, disksize, 1) > 0) { base = b; break; }
    }
    close(fd);
    if (base == UINT64_MAX) { fprintf(stderr, "no base offset passes the checks\n"); return 1; }

    // DM table: one linear target per extent, sectors of 512 bytes
    size_t sz = sizeof(struct dm_ioctl) + (size_t)nex * (sizeof(struct dm_target_spec) + PARAMS_MAX);
    char *buf = calloc(1, sz);
    if (!buf) { perror("calloc"); return 1; }
    struct dm_ioctl *io = (struct dm_ioctl *)buf;
    int ctl = open("/dev/mapper/control", O_RDWR);
    if (ctl < 0) { perror("/dev/mapper/control"); return 1; }

#define INIT(fl) do { memset(buf, 0, sz); io->version[0] = DM_VERSION_MAJOR; \
        io->version[1] = 0; io->version[2] = 0; io->data_size = sz; \
        io->data_start = sizeof(struct dm_ioctl); io->flags = (fl); \
        strncpy(io->name, name, sizeof io->name - 1); } while (0)

    INIT(0);
    if (ioctl(ctl, DM_DEV_CREATE, io) < 0) { perror("DM_DEV_CREATE"); return 1; }

    INIT(0);
    char *p = buf + sizeof(struct dm_ioctl);
    uint64_t sector = 0;
    for (int i = 0; i < nex; i++) {
        struct dm_target_spec *t = (struct dm_target_spec *)p;
        t->sector_start = sector;
        t->length = ex[i].len / 512;
        strcpy(t->target_type, "linear");
        char *params = p + sizeof *t;
        int n = snprintf(params, PARAMS_MAX, "%s %llu", disk,
                         (unsigned long long)((base + ex[i].doff) / 512));
        if (n < 0 || n >= PARAMS_MAX) { fprintf(stderr, "target parameters too long\n"); goto fail; }
        size_t step = (sizeof *t + n + 1 + 7) & ~7UL;
        t->next = step;
        p += step;
        sector += t->length;
    }
    io->target_count = nex;
    if (ioctl(ctl, DM_TABLE_LOAD, io) < 0) { perror("DM_TABLE_LOAD"); goto fail; }

    INIT(0); // resume: DM_DEV_SUSPEND without DM_SUSPEND_FLAG
    if (ioctl(ctl, DM_DEV_SUSPEND, io) < 0) { perror("DM_DEV_SUSPEND(resume)"); goto fail; }
    printf("base %llu extents %d sectors %llu dev %u:%u\n", (unsigned long long)base, nex,
           (unsigned long long)sector, (unsigned)((io->dev >> 8) & 0xfff),
           (unsigned)((io->dev & 0xff) | ((io->dev >> 12) & 0xfff00)));
    return 0;
fail:
    INIT(0);
    ioctl(ctl, DM_DEV_REMOVE, io);
    return 1;
}
