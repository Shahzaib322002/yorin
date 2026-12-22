import java.util.*; import java.util.regex.*;
public class Hello {
  public static void main(String[] a) {
    long t0 = System.nanoTime();
    StringBuilder html = new StringBuilder();
    for (int i = 0; i < 2000; i++) html.append("<div class=\"item\"><a href=\"/title/").append(i).append("\">Example title ").append(i).append("</a></div>");
    Pattern p = Pattern.compile("<a href=\"(/title/\\d+)\">([^<]+)</a>");
    Matcher m = p.matcher(html); Map<String,String> found = new LinkedHashMap<>();
    while (m.find()) found.put(m.group(1), m.group(2).toUpperCase(Locale.ROOT));
    long t1 = System.nanoTime();
    System.out.println("java " + System.getProperty("java.version") + " vm " + System.getProperty("java.vm.name") + " on " + System.getProperty("os.name"));
    System.out.println("parsed " + found.size() + " items in " + (t1 - t0) / 1_000_000 + " ms; heap used " + (Runtime.getRuntime().totalMemory() - Runtime.getRuntime().freeMemory()) / 1048576 + " MB");
  }
}
