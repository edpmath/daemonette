/* src/gui/ansi_renderer.vala
 * Renders ANSI tokenizer output into a Gtk.TextBuffer using text tags.
 */

namespace Daemonette {

    public class AnsiRenderer : Object {

        /**
         * Creates and registers a TextTag, reusing an existing one if present.
         * IMPORTANT: we do NOT use gtk_text_buffer_create_tag() / its varargs
         * variant. That C function is (buffer, tag_name, first_property_name,
         * ..., NULL) and calls va_arg() even when no property arguments are
         * given, which is undefined behavior. With some GCC/GLib builds the
         * garbage read is non-NULL and the renderer dies with
         * "g_param_spec_boxed: assertion 'G_TYPE_IS_BOXED (boxed_type)' failed"
         * (observed on GitHub runners; worked by luck on local builds).
         */
        private static Gtk.TextTag add_tag (Gtk.TextBuffer buffer, string name) {
            Gtk.TextTag? existing = buffer.tag_table.lookup (name);
            if (existing != null) {
                return existing;
            }
            var tag = new Gtk.TextTag (name);
            buffer.tag_table.add (tag);
            return tag;
        }

        public static void setup_tags (Gtk.TextBuffer buffer) {
            var bold_tag = add_tag (buffer, "ansi_bold");
            bold_tag.weight = (int) Pango.Weight.BOLD;

            var dim_tag = add_tag (buffer, "ansi_dim");
            dim_tag.foreground = "#888888";

            // Standard terminal colors (modern high-contrast palette for dark backgrounds)
            create_color_tag (buffer, "ansi_fg_30", "#5c6370"); // Black / Dark Grey
            create_color_tag (buffer, "ansi_fg_31", "#e06c75"); // Red
            create_color_tag (buffer, "ansi_fg_32", "#98c379"); // Green
            create_color_tag (buffer, "ansi_fg_33", "#e5c07b"); // Yellow
            create_color_tag (buffer, "ansi_fg_34", "#61afef"); // Blue
            create_color_tag (buffer, "ansi_fg_35", "#c678dd"); // Magenta
            create_color_tag (buffer, "ansi_fg_36", "#56b6c2"); // Cyan
            create_color_tag (buffer, "ansi_fg_37", "#abb2bf"); // White

            // Bright / high-intensity colors
            create_color_tag (buffer, "ansi_fg_90", "#7f848e");
            create_color_tag (buffer, "ansi_fg_91", "#ff6c6b");
            create_color_tag (buffer, "ansi_fg_92", "#98be65");
            create_color_tag (buffer, "ansi_fg_93", "#ecbe7b");
            create_color_tag (buffer, "ansi_fg_94", "#51afef");
            create_color_tag (buffer, "ansi_fg_95", "#a9a1e1");
            create_color_tag (buffer, "ansi_fg_96", "#46d9ff");
            create_color_tag (buffer, "ansi_fg_97", "#bbc2cf");
        }

        private static void create_color_tag (Gtk.TextBuffer buffer, string name, string hex_color) {
            var tag = add_tag (buffer, name);
            tag.foreground = hex_color;
        }

        /**
         * Inserts a line of text, interpreting ANSI escape codes and applying TextTags.
         */
        public static void insert_formatted (Gtk.TextBuffer buffer, string raw_text) {
            Gtk.TextIter end_iter;
            buffer.get_end_iter (out end_iter);

            var spans = AnsiTokenizer.tokenize (raw_text);
            foreach (var span in spans) {
                insert_with_style (buffer, ref end_iter, span.text, span.foreground_code, span.bold);
            }

            buffer.get_end_iter (out end_iter);
            buffer.insert (ref end_iter, "\n", -1);
        }

        private static void insert_with_style (Gtk.TextBuffer buffer, ref Gtk.TextIter iter, string text, int foreground_code, bool is_bold) {
            if (text == "") {
                return;
            }

            Gtk.TextMark start_mark = buffer.create_mark (null, iter, true);
            buffer.insert (ref iter, text, -1);

            Gtk.TextIter start_iter;
            buffer.get_iter_at_mark (out start_iter, start_mark);

            if (foreground_code >= 0) {
                buffer.apply_tag_by_name ("ansi_fg_%d".printf (foreground_code), start_iter, iter);
            }
            if (is_bold) {
                buffer.apply_tag_by_name ("ansi_bold", start_iter, iter);
            }

            buffer.delete_mark (start_mark);
        }
    }
}
