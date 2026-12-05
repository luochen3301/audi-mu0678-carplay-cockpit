import java.io.FileInputStream;
import java.util.Properties;
import java.util.TreeSet;

/** Prints every key whose value differs between two .properties files, as java.util.Properties reads them. */
public class PropDiff {
    public static void main(String[] a) throws Exception {
        Properties p = new Properties(), q = new Properties();
        try (FileInputStream f = new FileInputStream(a[0])) { p.load(f); }
        try (FileInputStream f = new FileInputStream(a[1])) { q.load(f); }
        TreeSet<String> keys = new TreeSet<>();
        for (Object k : p.keySet()) keys.add((String) k);
        for (Object k : q.keySet()) keys.add((String) k);
        for (String k : keys) {
            String x = p.getProperty(k), y = q.getProperty(k);
            if (x == null ? y != null : !x.equals(y)) System.out.println(k + " : " + x + " -> " + y);
        }
    }
}
