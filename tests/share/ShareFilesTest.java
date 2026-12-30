package dev.swift_host;

import java.io.File;
import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.Arrays;

public final class ShareFilesTest {
  private static void require(boolean success) {
    if (!success) throw new AssertionError();
  }

  public static void main(String[] args) throws Exception {
    File cache = new File(args[0], "cache");
    Path source = Path.of(args[0], "example 中文.zip");
    Files.writeString(source, "original");
    File one = ShareFiles.copy(cache, source.toFile());
    Files.writeString(source, "second");
    File two = ShareFiles.copy(cache, source.toFile());
    Files.delete(source);
    String key = one.getParentFile().getName();
    require(!one.equals(two) && one.getName().equals(source.getFileName().toString()));
    require(Files.readString(ShareFiles.find(cache, key, one.getName()).toPath()).equals("original"));
    require(Files.readString(two.toPath()).equals("second"));
    require(ShareFiles.find(cache, key, "../file") == null);
    require(ShareFiles.find(cache, "../" + key, one.getName()) == null);
    require(ShareFiles.find(cache, key, "other") == null);
    Path link = one.toPath().resolveSibling("link");
    Files.createSymbolicLink(link, two.toPath());
    require(ShareFiles.find(cache, key, "link") == null);
    Files.delete(link);
    try {
      ShareFiles.copy(cache, source.toFile());
      throw new AssertionError("missing source accepted");
    } catch (IOException expected) {}
    byte[] bytes = {1, 2, 3};
    File image = ShareFiles.image(cache, ".png", bytes);
    require(Arrays.equals(bytes, Files.readAllBytes(image.toPath())));
    require(one.setLastModified(System.currentTimeMillis() - ShareFiles.lifetime - 1000));
    require(ShareFiles.find(cache, key, one.getName()) == null);
    ShareFiles.prune(cache);
    require(!one.exists() && !one.getParentFile().exists() && two.exists() && image.exists());
    System.out.println("Share snapshots: delayed reads, isolation, names, images, failure and expiry passed");
  }
}
