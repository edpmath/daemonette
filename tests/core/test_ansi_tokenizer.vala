/* tests/core/test_ansi_tokenizer.vala
 * Unit tests for the GTK-free ANSI tokenizer.
 */

namespace Daemonette.Tests {

    public void register_ansi_tokenizer_tests () {
        GLib.Test.add_func ("/core/ansi_tokenizer/plain_text", test_plain_text);
        GLib.Test.add_func ("/core/ansi_tokenizer/styled_spans", test_styled_spans);
        GLib.Test.add_func ("/core/ansi_tokenizer/malformed_escape", test_malformed_escape);
        GLib.Test.add_func ("/core/ansi_tokenizer/strip_ansi", test_strip_ansi);
    }

    private void test_plain_text () {
        var spans = AnsiTokenizer.tokenize ("plain text");
        assert_true (spans.size == 1);
        assert_true (spans.get (0).text == "plain text");
        assert_true (!spans.get (0).bold);
        assert_true (spans.get (0).foreground_code == -1);
    }

    private void test_styled_spans () {
        string raw = "\x1b[1mReady\x1b[0m \x1b[32mSuccess\x1b[39m";
        var spans = AnsiTokenizer.tokenize (raw);

        assert_true (spans.size == 3);
        assert_true (spans.get (0).text == "Ready");
        assert_true (spans.get (0).bold);
        assert_true (spans.get (0).foreground_code == -1);
        assert_true (spans.get (1).text == " ");
        assert_true (!spans.get (1).bold);
        assert_true (spans.get (2).text == "Success");
        assert_true (!spans.get (2).bold);
        assert_true (spans.get (2).foreground_code == 32);
    }

    private void test_malformed_escape () {
        string malformed = "Prefix \x1b[31 Broken sequence without ending";
        var spans = AnsiTokenizer.tokenize (malformed);

        string joined = "";
        foreach (var span in spans) {
            joined += span.text;
        }

        assert_true (!joined.contains ("\x1b["));
        assert_true (joined.contains ("Prefix"));
        assert_true (joined.contains ("Broken sequence"));
    }

    private void test_strip_ansi () {
        string raw = "a\x1b[31mb\x1b[0mc";
        assert_true (AnsiTokenizer.strip_ansi (raw) == "abc");
    }
}
