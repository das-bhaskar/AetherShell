package bhaskar.aethershell.hub.service;

import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * Validates the body of POST /session/frame.
 *
 * <p>A frame is a list of touch points, each {@code x,y} with both values in
 * 0-255, separated by semicolons. The DS writes a semicolon after every point,
 * including the last; a frame without the final semicolon is also accepted. The
 * point {@code 255,255} is the pen-lift marker the DS inserts between strokes.
 *
 * <p>If the upload was cut off (the connection ended before the declared length
 * arrived), only the points followed by a semicolon are known to be whole. Those
 * are kept and the cut-off remainder is dropped, so a partial upload keeps what
 * the user drew up to that point instead of losing the whole frame.
 */
public final class FrameFormat {

    /** The largest frame body accepted, in bytes: about 16,000 points. */
    public static final int MAX_BYTES = 128 * 1024;

    private static final Pattern POINT = Pattern.compile("(\\d{1,3}),(\\d{1,3})");

    private FrameFormat() {
    }

    /**
     * Returns the frame in canonical form ({@code x,y;x,y;...;}).
     *
     * @param body     the request body as received
     * @param complete false if the upload was cut off before its declared end
     * @throws IllegalArgumentException if the frame has no points or contains a malformed point
     */
    public static String normalize(String body, boolean complete) {
        String points = body.strip();
        if (!complete) {
            points = points.substring(0, points.lastIndexOf(';') + 1);
        }
        if (points.endsWith(";")) {
            points = points.substring(0, points.length() - 1);
        }
        if (points.isEmpty()) {
            throw new IllegalArgumentException("The frame has no points");
        }

        String[] pairs = points.split(";", -1);
        for (int i = 0; i < pairs.length; i++) {
            Matcher m = POINT.matcher(pairs[i]);
            if (!m.matches() || Integer.parseInt(m.group(1)) > 255 || Integer.parseInt(m.group(2)) > 255) {
                throw new IllegalArgumentException(
                        "Point " + (i + 1) + " is not of the form x,y with values from 0 to 255");
            }
        }
        return points + ";";
    }
}
