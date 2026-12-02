package com.fm24.lnc.module.lnc;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Service;

@Service
public class LncFileStore {
  private static final Logger log = LoggerFactory.getLogger(LncFileStore.class);

  public static final List<String> REQUIRED_FILES = List.of(
      "fm24_geography.lnc", "fm24_club.lnc", "fm24_competition_other.lnc", "fm24_people.lnc");

  private volatile Path directory;
  private volatile Path gameLncDir;

  public LncFileStore(
      @Value("${app.lnc-dir:./data}") String directory,
      @Value("${app.game-lnc-dir:}") String gameLncDir) throws IOException {
    this.directory = Path.of(directory).toAbsolutePath().normalize();
    Files.createDirectories(this.directory);
    this.gameLncDir = parseOptionalPath(gameLncDir);
  }

  private static Path parseOptionalPath(String value) {
    if (value == null || value.isBlank()) return null;
    return Path.of(value.trim()).toAbsolutePath().normalize();
  }

  public Path directory() {
    return directory;
  }

  public Path gameLncDir() {
    return gameLncDir;
  }

  public void setDirectory(String value) throws IOException {
    Path next = Path.of(value).toAbsolutePath().normalize();
    Files.createDirectories(next);
    this.directory = next;
  }

  public void setGameLncDir(String value) {
    this.gameLncDir = parseOptionalPath(value);
  }

  public Path require(String name) {
    if (!REQUIRED_FILES.contains(name)) throw new IllegalArgumentException("Unsupported LNC file: " + name);
    Path file = directory.resolve(name).normalize();
    if (!file.startsWith(directory) || !Files.isRegularFile(file)) {
      throw new IllegalStateException("Missing LNC file: " + file);
    }
    return file;
  }

  public void saveAll(List<Map<String, String>> files) throws IOException {
    for (Map<String, String> item : files) {
      String name = item.get("name");
      String content = item.get("content");
      if (!REQUIRED_FILES.contains(name) || content == null) {
        throw new IllegalArgumentException("Only the supported fm24_*.lnc files are accepted");
      }
      Path written = directory.resolve(name);
      Files.writeString(written, content, StandardCharsets.UTF_8);
      mirrorToGameDir(written, name);
    }
  }

  public int syncAllToGameDir() {
    Path targetDir = gameLncDir;
    if (targetDir == null || targetDir.equals(directory) || !Files.isDirectory(targetDir)) {
      return 0;
    }
    int synced = 0;
    for (String name : REQUIRED_FILES) {
      Path source = directory.resolve(name);
      if (Files.isRegularFile(source) && mirrorToGameDir(source, name)) {
        synced++;
      }
    }
    return synced;
  }

  private boolean mirrorToGameDir(Path source, String name) {
    Path targetDir = gameLncDir;
    if (targetDir == null || targetDir.equals(directory) || !Files.isDirectory(targetDir)) {
      return false;
    }
    Path target = targetDir.resolve(name).normalize();
    if (!target.startsWith(targetDir)) {
      return false;
    }
    try {
      Files.copy(source, target, StandardCopyOption.REPLACE_EXISTING);
      log.info("Auto-synced {} -> {}", name, target);
      return true;
    } catch (IOException ex) {
      log.warn("Failed to auto-sync {} to {}: {}", name, target, ex.getMessage());
      return false;
    }
  }

  public Map<String, Object> status() {
    Map<String, Object> result = new LinkedHashMap<>();
    result.put("dir", directory.toString());
    result.put("allFilesFound", REQUIRED_FILES.stream().allMatch(n -> Files.isRegularFile(directory.resolve(n))));
    result.put("files", REQUIRED_FILES.stream().map(n -> Map.of(
        "name", n,
        "exists", Files.isRegularFile(directory.resolve(n)),
        "path", directory.resolve(n).toString())).toList());
    Path targetDir = gameLncDir;
    result.put("gameLncDir", targetDir == null ? "" : targetDir.toString());
    result.put("gameLncDirExists", targetDir != null && Files.isDirectory(targetDir));
    return result;
  }
}
