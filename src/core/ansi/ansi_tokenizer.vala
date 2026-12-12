/* src/core/ansi/ansi_tokenizer.vala
 * Pure ANSI SGR tokenizer for terminal output. This layer must stay free of
 * GTK/Pango so daemon and CLI code can use it on headless hosts.
 */

namespace Daemonette {

    public class AnsiSpan : Object {
        public string text { get; private set; }
        public bool bold { get; private set; }
        public int foreground_code { get; private set; }

        public AnsiSpan (string text, bool bold, int foreground_code) {
            this.text = text;
            this.bold = bold;
            this.foreground_code = foreground_code;
        }
    }

    public class AnsiTokenizer : Object {

        /**
         * Splits raw terminal text into styled text spans.
         *
         * foreground_code is -1 when the default terminal color is active,
         * otherwise it contains an ANSI SGR foreground code (30-37, 90-97).
         */
        public static Gee.List<AnsiSpan> tokenize (string raw_text) {
            var spans = new Gee.ArrayList<AnsiSpan> ();

            int foreground_code = -1;
            bool is_bold = false;
            int i = 0;
            int len = raw_text.length;

            while (i < len) {
                int esc_idx = raw_text.index_of ("\x1b[", i);
                if (esc_idx < 0) {
                    append_span (spans, raw_text.substring (i), foreground_code, is_bold);
                    break;
                }

                if (esc_idx > i) {
                    append_span (spans, raw_text.substring (i, esc_idx - i), foreground_code, is_bold);
                }

                // Parse an ANSI SGR sequence: \x1b[ ... m
                int m_idx = raw_text.index_of_char ('m', esc_idx);
                if (m_idx <= esc_idx) {
                    // Malformed sequence: drop the escape marker and keep scanning.
                    i = esc_idx + 2;
                    continue;
                }

                string params_str = raw_text.substring (esc_idx + 2, m_idx - (esc_idx + 2));
                parse_and_apply_codes (params_str, ref foreground_code, ref is_bold);
                i = m_idx + 1;
            }

            return spans;
        }

        /**
         * Strips ANSI escape codes from a string.
         */
        public static string strip_ansi (string text) {
            try {
                var regex = new GLib.Regex ("\\x1b\\[[0-9;]*[a-zA-Z]");
                return regex.replace_literal (text, -1, 0, "");
            } catch (GLib.RegexError e) {
                return text;
            }
        }

        private static void append_span (Gee.List<AnsiSpan> spans, string text, int foreground_code, bool is_bold) {
            if (text == "") {
                return;
            }
            spans.add (new AnsiSpan (text, is_bold, foreground_code));
        }

        private static void parse_and_apply_codes (string params_str, ref int foreground_code, ref bool is_bold) {
            string[] codes = params_str.split (";");
            foreach (var code in codes) {
                int code_num = int.parse (code.strip ());
                apply_ansi_code (code_num, ref foreground_code, ref is_bold);
            }
        }

        private static void apply_ansi_code (int code_num, ref int foreground_code, ref bool is_bold) {
            if (code_num == 0) {
                foreground_code = -1;
                is_bold = false;
                return;
            }

            if (code_num == 1) {
                is_bold = true;
                return;
            }

            if (code_num == 22) {
                is_bold = false;
                return;
            }

            if (code_num == 39) {
                foreground_code = -1;
                return;
            }

            if (is_valid_color_code (code_num)) {
                foreground_code = code_num;
                return;
            }
        }

        private static bool is_valid_color_code (int code_num) {
            if (code_num >= 30 && code_num <= 37) {
                return true;
            }
            return code_num >= 90 && code_num <= 97;
        }
    }
}
