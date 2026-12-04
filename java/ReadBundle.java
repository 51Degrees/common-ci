/* *********************************************************************
 * This Original Work is copyright of 51 Degrees Mobile Experts Limited.
 * Copyright 2026 51 Degrees Mobile Experts Limited, Davidson House,
 * Forbury Square, Reading, Berkshire, United Kingdom RG1 3EU.
 *
 * This Original Work is licensed under the European Union Public Licence
 * (EUPL) v.1.2 and is subject to its terms as set out below.
 *
 * If a copy of the EUPL was not distributed with this file, You can obtain
 * one at https://opensource.org/licenses/EUPL-1.2.
 *
 * The 'Compatible Licences' set out in the Appendix to the EUPL (as may be
 * amended by the European Commission) shall be deemed incompatible for
 * the purposes of the Work and the provisions of the compatibility
 * clause in Article 5 of the EUPL shall not apply.
 *
 * If using the Work as, or as part of, a network application, by
 * including the attribution notice(s) required under Article 5 of the EUPL
 * in the end user terms of the application under an appropriate heading,
 * such notice(s) shall fulfill the requirements of that article.
 * ********************************************************************* */

import java.io.BufferedInputStream;
import java.io.FileInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.util.zip.ZipEntry;
import java.util.zip.ZipFile;
import java.util.zip.ZipInputStream;

/**
 * Reads a publishing bundle from start to end as a stream, the way the Central
 * Portal reads it, and fails if any entry cannot be read. A reader that starts
 * from the archive's central directory, as .NET's ZipFile and unzip do, reads
 * a bundle the Portal rejects. ZipInputStream takes a record it does not
 * expect as the end of the archive, so the entries it reads are counted
 * against the central directory as well.
 *
 * Run with the JDK's source launcher: java java/ReadBundle.java bundle.zip
 */
public class ReadBundle {
    public static void main(String[] args) throws IOException {
        if (args.length != 1) {
            System.err.println("Usage: java ReadBundle.java <bundle.zip>");
            System.exit(2);
        }
        int entries = 0;
        long bytes = 0;
        byte[] buffer = new byte[65536];
        try (InputStream file = new BufferedInputStream(new FileInputStream(args[0]));
             ZipInputStream zip = new ZipInputStream(file)) {
            ZipEntry entry;
            while ((entry = zip.getNextEntry()) != null) {
                int read;
                while ((read = zip.read(buffer)) > 0) {
                    bytes += read;
                }
                entries++;
            }
        } catch (IOException e) {
            System.err.println("The publishing bundle " + args[0] +
                " cannot be read as a stream after " + entries + " entries: " + e);
            System.exit(1);
        }
        int listed;
        try (ZipFile zip = new ZipFile(args[0])) {
            listed = zip.size();
        }
        if (entries != listed) {
            System.err.println("The publishing bundle " + args[0] + " lists " +
                listed + " entries, but only " + entries + " read as a stream.");
            System.exit(1);
        }
        if (entries == 0) {
            System.err.println("The publishing bundle " + args[0] + " has no entries.");
            System.exit(1);
        }
        System.out.println("Read the publishing bundle as a stream: " + entries +
            " entries, " + bytes + " bytes.");
    }
}
