// EncoreTroll addition (not upstream). See unzip.h.
#include "unzip.h"

#include <algorithm>
#include <cerrno>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <sys/stat.h>
#include <unistd.h>
#include <vector>
#include <zlib.h>

namespace {

uint16_t u16(const uint8_t *p) { return (uint16_t)(p[0] | (p[1] << 8)); }
uint32_t u32(const uint8_t *p) { return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24); }
uint64_t u64(const uint8_t *p) { return (uint64_t)u32(p) | ((uint64_t)u32(p + 4) << 32); }

bool readAt(FILE *f, uint64_t offset, void *buf, size_t size) {
    if (fseeko(f, (off_t)offset, SEEK_SET)) return false;
    return size == 0 || fread(buf, 1, size, f) == size;
}

bool makeDirs(const std::string &path) {
    std::string cur;
    size_t i = 0;
    if (!path.empty() && path[0] == '/') { cur = "/"; i = 1; }
    while (i <= path.size()) {
        size_t slash = path.find('/', i);
        std::string part = path.substr(i, slash == std::string::npos ? std::string::npos : slash - i);
        if (!part.empty() && part != ".") {
            if (!cur.empty() && cur.back() != '/') cur += '/';
            cur += part;
            if (mkdir(cur.c_str(), 0755) && errno != EEXIST) return false;
            // stat (not lstat): destination paths legitimately pass through
            // symlinked system dirs (/var -> /private/var on macOS/iOS).
            // Symlinks inside the archive are separately checked to point
            // back inside the destination (safeLinkTarget).
            struct stat st;
            if (stat(cur.c_str(), &st) || !S_ISDIR(st.st_mode)) return false;
        }
        if (slash == std::string::npos) break;
        i = slash + 1;
    }
    return true;
}

std::string parentOf(const std::string &path) {
    size_t slash = path.rfind('/');
    return slash == std::string::npos ? std::string() : path.substr(0, slash);
}

// A zip entry name is safe when it is relative and no component escapes.
bool safeName(const std::string &name) {
    if (name.empty() || name[0] == '/' || name[0] == '\\') return false;
    size_t i = 0;
    while (i <= name.size()) {
        size_t slash = name.find('/', i);
        std::string part = name.substr(i, slash == std::string::npos ? std::string::npos : slash - i);
        if (part == "..") return false;
        if (part.find('\\') != std::string::npos) return false;
        if (slash == std::string::npos) break;
        i = slash + 1;
    }
    return true;
}

// A symlink target is safe when it is relative and, resolved lexically from
// the link's folder inside the destination, stays inside the destination.
bool safeLinkTarget(const std::string &linkRel, const std::string &target) {
    if (target.empty() || target[0] == '/') return false;
    int depth = 0;
    std::string dir = parentOf(linkRel);
    size_t i = 0;
    while (i <= dir.size() && !dir.empty()) {
        size_t slash = dir.find('/', i);
        std::string part = dir.substr(i, slash == std::string::npos ? std::string::npos : slash - i);
        if (!part.empty() && part != ".") depth++;
        if (slash == std::string::npos) break;
        i = slash + 1;
    }
    i = 0;
    while (i <= target.size()) {
        size_t slash = target.find('/', i);
        std::string part = target.substr(i, slash == std::string::npos ? std::string::npos : slash - i);
        if (part == "..") { if (--depth < 0) return false; }
        else if (!part.empty() && part != ".") depth++;
        if (slash == std::string::npos) break;
        i = slash + 1;
    }
    return true;
}

struct Entry {
    std::string name;
    uint16_t method = 0;
    uint32_t crc = 0;
    uint64_t compressed = 0, uncompressed = 0, localOffset = 0;
    uint32_t externalAttrs = 0;
};

bool extractEntry(FILE *zip, const Entry &e, const std::string &dest, std::string &error) {
    uint8_t local[30];
    if (!readAt(zip, e.localOffset, local, sizeof local) || u32(local) != 0x04034b50) {
        error = "IPA 损坏：本地文件头无效（" + e.name + "）";
        return false;
    }
    uint64_t dataOffset = e.localOffset + 30 + u16(local + 26) + u16(local + 28);
    if (fseeko(zip, (off_t)dataOffset, SEEK_SET)) { error = "IPA 读取失败"; return false; }

    const uint32_t mode = e.externalAttrs >> 16;
    const bool isLink = (mode & 0170000) == 0120000;

    if (isLink) {
        if (e.uncompressed > 4096) { error = "符号链接过长：" + e.name; return false; }
        std::string target;
        // Link targets in IPAs are stored uncompressed in practice; support
        // deflate too by inflating into memory (it is tiny).
        std::vector<uint8_t> raw((size_t)e.compressed);
        if (!raw.empty() && fread(raw.data(), 1, raw.size(), zip) != raw.size()) { error = "IPA 读取失败"; return false; }
        if (e.method == 0) target.assign((const char *)raw.data(), raw.size());
        else if (e.method == 8) {
            target.resize((size_t)e.uncompressed);
            z_stream zs{};
            zs.next_in = raw.data(); zs.avail_in = (uInt)raw.size();
            zs.next_out = (Bytef *)target.data(); zs.avail_out = (uInt)target.size();
            bool ok = inflateInit2(&zs, -MAX_WBITS) == Z_OK && inflate(&zs, Z_FINISH) == Z_STREAM_END;
            inflateEnd(&zs);
            if (!ok) { error = "解压失败：" + e.name; return false; }
        } else { error = "不支持的压缩方式：" + e.name; return false; }
        if (!safeLinkTarget(e.name, target)) { error = "拒绝指向包外的符号链接：" + e.name; return false; }
        if (!makeDirs(parentOf(dest))) { error = "无法创建目录"; return false; }
        unlink(dest.c_str());
        if (symlink(target.c_str(), dest.c_str())) { error = "无法创建符号链接：" + e.name; return false; }
        return true;
    }

    if (!makeDirs(parentOf(dest))) { error = "无法创建目录：" + parentOf(e.name); return false; }
    FILE *out = fopen(dest.c_str(), "wb");
    if (!out) { error = "无法写入：" + e.name; return false; }

    bool ok = true;
    uint64_t remaining = e.compressed, produced = 0;
    uLong crc = crc32(0, nullptr, 0);
    std::vector<uint8_t> in(128 * 1024), buf(128 * 1024);
    z_stream zs{};
    if (e.method == 8) ok = inflateInit2(&zs, -MAX_WBITS) == Z_OK;
    else if (e.method != 0) { fclose(out); error = "不支持的压缩方式（仅支持 stored/deflate）：" + e.name; return false; }

    while (ok && remaining > 0) {
        size_t want = (size_t)std::min<uint64_t>(remaining, in.size());
        size_t got = fread(in.data(), 1, want, zip);
        if (got == 0) { ok = false; break; }
        remaining -= got;
        if (e.method == 0) {
            crc = crc32(crc, in.data(), (uInt)got);
            produced += got;
            ok = fwrite(in.data(), 1, got, out) == got;
        } else {
            zs.next_in = in.data(); zs.avail_in = (uInt)got;
            while (ok && zs.avail_in > 0) {
                zs.next_out = buf.data(); zs.avail_out = (uInt)buf.size();
                int r = inflate(&zs, Z_NO_FLUSH);
                size_t have = buf.size() - zs.avail_out;
                if (have) {
                    crc = crc32(crc, buf.data(), (uInt)have);
                    produced += have;
                    ok = fwrite(buf.data(), 1, have, out) == have;
                }
                if (r == Z_STREAM_END) break;
                if (r != Z_OK && r != Z_BUF_ERROR) ok = false;
                if (r == Z_BUF_ERROR && have == 0) break;
            }
        }
    }
    if (e.method == 8) inflateEnd(&zs);
    if (fclose(out)) ok = false;
    if (!ok) { error = "解压失败：" + e.name; return false; }
    if (produced != e.uncompressed) { error = "解压大小不符：" + e.name; return false; }
    if ((uint32_t)crc != e.crc) { error = "CRC 校验失败，IPA 可能已损坏：" + e.name; return false; }
    mode_t perm = (mode_t)(mode & 0777);
    chmod(dest.c_str(), perm ? perm : 0644);
    return true;
}

} // namespace

bool encore_unzip(const std::string &zipPath, const std::string &destDir, std::string &error,
                  const std::function<void(const std::string &)> &log) {
    FILE *zip = fopen(zipPath.c_str(), "rb");
    if (!zip) { error = "无法打开 IPA 文件"; return false; }
    struct Closer { FILE *f; ~Closer() { fclose(f); } } closer{zip};

    if (fseeko(zip, 0, SEEK_END)) { error = "IPA 读取失败"; return false; }
    uint64_t size = (uint64_t)ftello(zip);
    if (size < 22) { error = "这不是有效的 IPA（文件太小）"; return false; }

    // Find the End Of Central Directory record.
    uint64_t tailSize = std::min<uint64_t>(size, 22 + 65535);
    std::vector<uint8_t> tail((size_t)tailSize);
    if (!readAt(zip, size - tailSize, tail.data(), tail.size())) { error = "IPA 读取失败"; return false; }
    int64_t eocd = -1;
    for (int64_t i = (int64_t)tail.size() - 22; i >= 0; i--) {
        if (u32(&tail[(size_t)i]) == 0x06054b50 && i + 22 + u16(&tail[(size_t)i + 20]) == (int64_t)tail.size()) { eocd = i; break; }
    }
    if (eocd < 0) { error = "这不是有效的 IPA（找不到 ZIP 目录）"; return false; }
    const uint8_t *rec = &tail[(size_t)eocd];
    uint64_t count = u16(rec + 10);
    uint64_t cdSize = u32(rec + 12), cdOffset = u32(rec + 16);
    if (count == 0xffff || cdSize == 0xffffffff || cdOffset == 0xffffffff) {
        // ZIP64: locator sits right before the EOCD.
        uint64_t eocdAt = size - tailSize + (uint64_t)eocd;
        uint8_t loc[20];
        if (eocdAt < 20 || !readAt(zip, eocdAt - 20, loc, sizeof loc) || u32(loc) != 0x07064b50) {
            error = "IPA 的 ZIP64 目录无效"; return false;
        }
        uint8_t rec64[56];
        if (!readAt(zip, u64(loc + 8), rec64, sizeof rec64) || u32(rec64) != 0x06064b50) {
            error = "IPA 的 ZIP64 目录无效"; return false;
        }
        count = u64(rec64 + 32); cdSize = u64(rec64 + 40); cdOffset = u64(rec64 + 48);
    }
    if (cdOffset + cdSize > size) { error = "IPA 损坏：目录越界"; return false; }

    std::vector<Entry> entries;
    uint64_t at = cdOffset;
    for (uint64_t i = 0; i < count; i++) {
        uint8_t head[46];
        if (!readAt(zip, at, head, sizeof head) || u32(head) != 0x02014b50) { error = "IPA 损坏：目录项无效"; return false; }
        Entry e;
        e.method = u16(head + 10);
        e.crc = u32(head + 16);
        e.compressed = u32(head + 20);
        e.uncompressed = u32(head + 24);
        e.localOffset = u32(head + 42);
        e.externalAttrs = u32(head + 38);
        uint16_t nameLen = u16(head + 28), extraLen = u16(head + 30), commentLen = u16(head + 32);
        std::vector<uint8_t> name(nameLen);
        if (!readAt(zip, at + 46, name.data(), name.size())) { error = "IPA 读取失败"; return false; }
        e.name.assign((const char *)name.data(), name.size());
        // ZIP64 extra field: values appear in a fixed order when saturated.
        if (extraLen) {
            std::vector<uint8_t> extra(extraLen);
            if (!readAt(zip, at + 46 + nameLen, extra.data(), extra.size())) { error = "IPA 读取失败"; return false; }
            for (size_t p = 0; p + 4 <= extra.size();) {
                uint16_t tag = u16(&extra[p]), len = u16(&extra[p + 2]);
                if (p + 4 + len > extra.size()) break;
                if (tag == 0x0001) {
                    size_t q = p + 4, end = q + len;
                    if (e.uncompressed == 0xffffffff && q + 8 <= end) { e.uncompressed = u64(&extra[q]); q += 8; }
                    if (e.compressed == 0xffffffff && q + 8 <= end) { e.compressed = u64(&extra[q]); q += 8; }
                    if (e.localOffset == 0xffffffff && q + 8 <= end) { e.localOffset = u64(&extra[q]); q += 8; }
                }
                p += 4 + len;
            }
        }
        at += 46 + nameLen + extraLen + commentLen;
        if (!safeName(e.name)) { error = "拒绝不安全的路径：" + e.name; return false; }
        entries.push_back(std::move(e));
    }

    if (!makeDirs(destDir)) { error = "无法创建工作目录"; return false; }
    size_t done = 0;
    for (const Entry &e : entries) {
        std::string dest = destDir + "/" + e.name;
        if (!e.name.empty() && e.name.back() == '/') {
            if (!makeDirs(dest)) { error = "无法创建目录：" + e.name; return false; }
        } else if (!extractEntry(zip, e, dest, error)) {
            return false;
        }
        if (log && (++done % 200 == 0 || done == entries.size()))
            log("解包中… " + std::to_string(done) + "/" + std::to_string(entries.size()));
    }
    return true;
}
