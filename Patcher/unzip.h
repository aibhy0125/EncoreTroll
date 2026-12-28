#pragma once
// EncoreTroll addition (not upstream): minimal ZIP extraction for IPA files.
// Stored + deflate entries, streamed through zlib so large apps are never held
// in memory. Preserves executable bits and in-bundle symlinks, and refuses
// absolute paths / ".." components (path traversal).
#include <functional>
#include <string>

// Extracts `zipPath` below `destDir` (created if needed). Returns false and
// sets `error` (Chinese, user-facing) on failure. `log` may be empty.
bool encore_unzip(const std::string &zipPath, const std::string &destDir,
                  std::string &error,
                  const std::function<void(const std::string &)> &log = nullptr);
