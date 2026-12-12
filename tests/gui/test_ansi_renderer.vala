/* tests/gui/test_ansi_renderer.vala
 * Unit tests for the GTK ANSI renderer and Pango/Gtk.TextBuffer text tags.
 */

namespace Daemonette.Tests {

    public void register_ansi_renderer_tests () {
        GLib.Test.add_func ("/gui/ansi_renderer/setup_tags", test_ansi_renderer_setup_tags);
        GLib.Test.add_func ("/gui/ansi_renderer/insert_formatted", test_ansi_renderer_insert_formatted);
        GLib.Test.add_func ("/gui/ansi_renderer/malformed_escape", test_ansi_renderer_malformed_escape);
    }

    private void test_ansi_renderer_setup_tags () {
        var buffer = new Gtk.TextBuffer (null);
        AnsiRenderer.setup_tags (buffer);

        var table = buffer.tag_table;
        assert_true (table.lookup ("ansi_bold") != null);
        assert_true (table.lookup ("ansi_dim") != null);
        assert_true (table.lookup ("ansi_fg_31") != null);
        assert_true (table.lookup ("ansi_fg_32") != null);
        assert_true (table.lookup ("ansi_fg_91") != null);
    }

    private void test_ansi_renderer_insert_formatted () {
        var buffer = new Gtk.TextBuffer (null);
        AnsiRenderer.setup_tags (buffer);

        string raw = "\x1b[1mReady\x1b[0m \x1b[32mSuccess\x1b[39m";
        AnsiRenderer.insert_formatted (buffer, raw);

        string text = buffer.text;
        // Raw escape sequence should have been stripped from visible text
        assert_true (!text.contains ("\x1b["));
        assert_true (text.contains ("Ready Success"));
        assert_true (text.has_suffix ("\n"));
    }

    private void test_ansi_renderer_malformed_escape () {
        var buffer = new Gtk.TextBuffer (null);
        AnsiRenderer.setup_tags (buffer);

        // Malformed or incomplete sequence missing 'm' terminator
        string malformed = "Prefix \x1b[31 Broken sequence without ending";
        AnsiRenderer.insert_formatted (buffer, malformed);

        string text = buffer.text;
        assert_true (text.contains ("Prefix"));
        assert_true (text.contains ("Broken sequence"));
    }
}
