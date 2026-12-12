/* tests/ipc/test_ipc_framing.vala
 * Unit tests for incremental NDJSON framing.
 */

namespace Daemonette.Tests {

    public void register_ipc_framing_tests () {
        GLib.Test.add_func ("/ipc/framing/split_and_multiple_frames", test_split_and_multiple_frames);
        GLib.Test.add_func ("/ipc/framing/crlf_and_blank_lines", test_crlf_and_blank_lines);
        GLib.Test.add_func ("/ipc/framing/oversized_frame", test_oversized_frame);
        GLib.Test.add_func ("/ipc/framing/invalid_utf8", test_invalid_utf8);
        GLib.Test.add_func ("/ipc/framing/nul_byte", test_nul_byte);
        GLib.Test.add_func ("/ipc/framing/feed_after_failure", test_feed_after_failure);
    }

    private static uint8[] bytes_of (string text) {
        var data = new uint8[text.length];
        for (int index = 0; index < text.length; index++) {
            data[index] = (uint8) text[index];
        }
        return data;
    }

    private void test_split_and_multiple_frames () {
        var framer = new Ipc.NdjsonFramer ();
        var frames = new Gee.ArrayList<string> ();
        framer.frame_received.connect ((line) => {
            frames.add (line);
        });

        assert_true (framer.feed (bytes_of ("{\"a\":")));
        assert_true (framer.feed (bytes_of ("1}\n{\"b\":2}\n")));
        assert_true (frames.size == 2);
        assert_true (frames[0] == "{\"a\":1}");
        assert_true (frames[1] == "{\"b\":2}");
    }

    private void test_crlf_and_blank_lines () {
        var framer = new Ipc.NdjsonFramer ();
        var frames = new Gee.ArrayList<string> ();
        framer.frame_received.connect ((line) => {
            frames.add (line);
        });

        assert_true (framer.feed (bytes_of ("\n\r\n{\"a\":1}\r\n\n")));
        assert_true (frames.size == 1);
        assert_true (frames[0] == "{\"a\":1}");
    }

    private void test_oversized_frame () {
        var framer = new Ipc.NdjsonFramer ();
        framer.max_frame_bytes = 8;
        bool failed = false;
        string reason = "";
        framer.framing_failed.connect ((message) => {
            failed = true;
            reason = message;
        });

        assert_false (framer.feed (bytes_of ("123456789")));
        assert_true (failed);
        assert_true (reason.contains ("exceeds"));
    }

    private void test_invalid_utf8 () {
        var framer = new Ipc.NdjsonFramer ();
        bool failed = false;
        framer.framing_failed.connect ((message) => {
            failed = true;
        });

        uint8[] bytes = { 0xff, 0xfe, '\n' };
        assert_false (framer.feed (bytes));
        assert_true (failed);
    }

    private void test_nul_byte () {
        var framer = new Ipc.NdjsonFramer ();
        bool failed = false;
        framer.framing_failed.connect ((message) => {
            failed = true;
        });

        uint8[] bytes = { '{', '}', 0x00, '\n' };
        assert_false (framer.feed (bytes));
        assert_true (failed);
    }

    private void test_feed_after_failure () {
        var framer = new Ipc.NdjsonFramer ();
        framer.max_frame_bytes = 4;
        assert_false (framer.feed (bytes_of ("12345")));
        assert_false (framer.feed (bytes_of ("{}\n")));

        framer.reset ();
        var frames = new Gee.ArrayList<string> ();
        framer.frame_received.connect ((line) => {
            frames.add (line);
        });
        assert_true (framer.feed (bytes_of ("{}\n")));
        assert_true (frames.size == 1);
    }
}
