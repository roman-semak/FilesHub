#ifndef DUALPANE_CARCHIVE_SHIM_H
#define DUALPANE_CARCHIVE_SHIM_H

// Declarations taken from libarchive 3.7's archive.h / archive_entry.h (BSD-2-Clause): only the
// functions DualPane calls. The macOS SDK has the library but not its headers (ADR 0015). These
// signatures have been stable across libarchive 3.x, which is what macOS 14+ ships.

#include <stddef.h>
#include <stdint.h>
#include <sys/types.h>
#include <time.h>

struct archive;
struct archive_entry;

#define DP_ARCHIVE_EOF 1
#define DP_ARCHIVE_OK 0
#define DP_ARCHIVE_RETRY (-10)
#define DP_ARCHIVE_WARN (-20)
#define DP_ARCHIVE_FAILED (-25)
#define DP_ARCHIVE_FATAL (-30)

#define DP_AE_IFMT 0170000
#define DP_AE_IFREG 0100000
#define DP_AE_IFLNK 0120000
#define DP_AE_IFDIR 0040000

// archive_format() codes: the high byte pair is the format family.
#define DP_ARCHIVE_FORMAT_BASE_MASK 0xff0000
#define DP_ARCHIVE_FORMAT_ZIP 0x50000

// MARK: Errors

const char *archive_error_string(struct archive *);
int archive_errno(struct archive *);

// MARK: Reading

struct archive *archive_read_new(void);
int archive_read_support_filter_all(struct archive *);
int archive_read_support_format_all(struct archive *);
int archive_read_support_format_raw(struct archive *);
int archive_read_set_options(struct archive *, const char *options);
// libarchive keeps its own copy of the passphrase and wipes it in archive_read_free.
int archive_read_add_passphrase(struct archive *, const char *passphrase);
int archive_read_open_filename(struct archive *, const char *filename, size_t block_size);
int archive_read_next_header(struct archive *, struct archive_entry **);
ssize_t archive_read_data(struct archive *, void *buffer, size_t size);
int archive_read_data_skip(struct archive *);
int archive_read_free(struct archive *);
// The format of the archive being read; valid once the first header has been read.
int archive_format(struct archive *);

// MARK: Entries

const char *archive_entry_pathname(struct archive_entry *);
const char *archive_entry_pathname_utf8(struct archive_entry *);
mode_t archive_entry_filetype(struct archive_entry *);
mode_t archive_entry_perm(struct archive_entry *);
int64_t archive_entry_size(struct archive_entry *);
int archive_entry_size_is_set(struct archive_entry *);
time_t archive_entry_mtime(struct archive_entry *);
int archive_entry_mtime_is_set(struct archive_entry *);
const char *archive_entry_symlink(struct archive_entry *);
const char *archive_entry_symlink_utf8(struct archive_entry *);
const char *archive_entry_hardlink(struct archive_entry *);
const char *archive_entry_hardlink_utf8(struct archive_entry *);
int archive_entry_is_encrypted(struct archive_entry *);

struct archive_entry *archive_entry_new(void);
void archive_entry_free(struct archive_entry *);
void archive_entry_set_pathname_utf8(struct archive_entry *, const char *);
void archive_entry_set_filetype(struct archive_entry *, unsigned int);
void archive_entry_set_perm(struct archive_entry *, mode_t);
void archive_entry_set_size(struct archive_entry *, int64_t);
void archive_entry_set_mtime(struct archive_entry *, time_t, long);
void archive_entry_set_symlink_utf8(struct archive_entry *, const char *);

// MARK: Writing

typedef ssize_t dp_archive_write_callback(struct archive *, void *client_data, const void *buffer, size_t length);
typedef int dp_archive_open_callback(struct archive *, void *client_data);
typedef int dp_archive_close_callback(struct archive *, void *client_data);

struct archive *archive_write_new(void);
int archive_write_set_format_zip(struct archive *);
int archive_write_set_format_pax_restricted(struct archive *);
int archive_write_add_filter_gzip(struct archive *);
int archive_write_set_options(struct archive *, const char *options);
int archive_write_set_bytes_in_last_block(struct archive *, int bytes_in_last_block);
int archive_write_open(struct archive *, void *client_data, dp_archive_open_callback *,
                       dp_archive_write_callback *, dp_archive_close_callback *);
int archive_write_header(struct archive *, struct archive_entry *);
ssize_t archive_write_data(struct archive *, const void *buffer, size_t length);
int archive_write_finish_entry(struct archive *);
int archive_write_close(struct archive *);
int archive_write_free(struct archive *);

#endif
