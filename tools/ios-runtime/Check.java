import java.nio.charset.Charset;
import java.security.MessageDigest;
import java.time.*;
import java.time.format.DateTimeFormatter;
import java.util.Locale;
import java.util.logging.Logger;
public class Check {
  public static void main(String[] a) throws Exception {
    long t = System.nanoTime();
    byte[] d = MessageDigest.getInstance("MD5").digest("x".getBytes());
    System.out.printf("md5 %02x%02x, sha256 ok %b%n", d[0], d[1], MessageDigest.getInstance("SHA-256") != null);
    System.out.println("tokyo " + ZonedDateTime.of(2026,1,1,0,0,0,0, ZoneId.of("Asia/Tokyo")).toInstant());
    System.out.println("ja " + DateTimeFormatter.ofPattern("yyyy年M月d日 EEEE", Locale.JAPANESE).format(LocalDate.of(2026,12,14)));
    System.out.println("sjis " + new String(new byte[]{(byte)0x82,(byte)0xa0}, Charset.forName("Shift_JIS")) + " euc-kr " + Charset.isSupported("EUC-KR") + " gbk " + Charset.isSupported("GBK"));
    Logger.getLogger("x").fine("y");
    Class.forName("sun.misc.Unsafe");
    System.out.printf("checks %d ms%n", (System.nanoTime()-t)/1000000);
  }
}
