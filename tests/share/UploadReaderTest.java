import java.io.BufferedInputStream;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.List;
import java.util.zip.ZipEntry;
import java.util.zip.ZipFile;
import java.util.zip.ZipInputStream;

public final class UploadReaderTest {
  public static void main(String[] args) throws Exception {
    Path file = Path.of(args[0]);
    try (ZipFile index = new ZipFile(file.toFile());
         ZipInputStream stream = new ZipInputStream(new BufferedInputStream(Files.newInputStream(file)))) {
      for (String name : List.of("source/", "source/empty/", "source/nested/", "source/nested/café.bin", "source/zero")) {
        ZipEntry local = stream.getNextEntry(), central = index.getEntry(name);
        if (local == null || central == null || !name.equals(local.getName())
            || local.getSize() != central.getSize() || local.getCrc() != central.getCrc()) {
          throw new AssertionError("Expected local and central entries for " + name);
        }
        byte[] bytes = stream.readAllBytes();
        if (bytes.length != (name.endsWith(".bin") ? 131073 : 0)) throw new AssertionError(name);
        for (byte value : bytes) if (value != 42) throw new AssertionError("Bad content");
      }
      if (stream.getNextEntry() != null || index.size() != 5) throw new AssertionError("Unexpected entries");
    }
    System.out.println("ZIP snapshots verified with sequential and random access");
  }
}
