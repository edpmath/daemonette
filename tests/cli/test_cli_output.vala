/* tests/cli/test_cli_output.vala
 * Unit tests for the pure formatting and JSON helpers of CliOutput.
 */

namespace Daemonette.Tests {

    public void register_cli_output_tests () {
        GLib.Test.add_func ("/cli/output/text_helpers", test_text_helpers);
        GLib.Test.add_func ("/cli/output/uptime_and_bytes", test_uptime_and_bytes);
        GLib.Test.add_func ("/cli/output/json_accessors", test_json_accessors);
    }

    private void test_text_helpers () {
        assert_true (Cli.CliOutput.truncate ("hello", 10) == "hello");
        assert_true (Cli.CliOutput.truncate ("abcdef", 5) == "ab...");
        assert_true (Cli.CliOutput.truncate ("abcdef", 3) == "abc");
        assert_true (Cli.CliOutput.truncate ("abcdef", 0) == "abcdef");

        assert_true (Cli.CliOutput.pad ("ab", 4) == "ab  ");
        assert_true (Cli.CliOutput.pad ("abcdef", 4) == "abcdef");
        assert_true (Cli.CliOutput.pad_right ("ab", 4) == "  ab");
        assert_true (Cli.CliOutput.pad_right ("abcdef", 4) == "abcdef");
    }

    private void test_uptime_and_bytes () {
        // Integer-based formatting is locale independent.
        assert_true (Cli.CliOutput.format_uptime (0) == "00m00s");
        assert_true (Cli.CliOutput.format_uptime (65) == "01m05s");
        assert_true (Cli.CliOutput.format_uptime (3700) == "1h01m");
        assert_true (Cli.CliOutput.format_uptime (-5) == "00m00s");

        // Locale-agnostic assertions for the decimal formats.
        assert_true (Cli.CliOutput.format_bytes (512) == "512B");
        assert_true (Cli.CliOutput.format_bytes (2048).has_suffix ("KB"));
        assert_true (Cli.CliOutput.format_bytes (5 * 1024 * 1024).has_suffix ("MB"));
        assert_true (Cli.CliOutput.format_bytes (2LL * 1024 * 1024 * 1024).has_suffix ("GB"));
    }

    private void test_json_accessors () {
        var object = new Json.Object ();
        object.set_string_member ("s", "text");
        object.set_int_member ("i", 42);
        object.set_double_member ("d", 1.5);
        object.set_boolean_member ("b", true);

        var nested = new Json.Object ();
        nested.set_string_member ("inner", "value");
        object.set_member ("o", Daemonette.Ipc.JsonRpc.object_to_node (nested));

        var array = new Json.Array ();
        array.add_int_element (1);
        object.set_array_member ("a", array);

        assert_true (Cli.CliOutput.json_string (object, "s") == "text");
        assert_true (Cli.CliOutput.json_string (object, "missing", "fallback") == "fallback");
        assert_true (Cli.CliOutput.json_string (object, "i", "fallback") == "fallback");

        assert_true (Cli.CliOutput.json_int (object, "i") == 42);
        assert_true (Cli.CliOutput.json_int (object, "missing", 7) == 7);
        assert_true (Cli.CliOutput.json_int_or_null (object, "s") == null);

        var doubled = Cli.CliOutput.json_double_or_null (object, "d");
        assert_true (doubled != null && doubled == 1.5);
        var from_int = Cli.CliOutput.json_double_or_null (object, "i");
        assert_true (from_int != null && from_int == 42.0);

        assert_true (Cli.CliOutput.json_bool (object, "b"));
        assert_false (Cli.CliOutput.json_bool (object, "missing"));

        assert_true (Cli.CliOutput.json_object (object, "o") != null);
        assert_null (Cli.CliOutput.json_object (object, "s"));
        assert_true (Cli.CliOutput.json_array (object, "a") != null);
        assert_null (Cli.CliOutput.json_array (object, "s"));

        assert_true (Cli.CliOutput.int64_text (null) == "-");
        assert_true (Cli.CliOutput.int64_text (5) == "5");
        assert_true (Cli.CliOutput.double_text (null) == "-");
        assert_true (Cli.CliOutput.double_text (1.5).has_suffix ("%"));
    }
}
