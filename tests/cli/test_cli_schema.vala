/* tests/cli/test_cli_schema.vala
 * Structural tests for the machine-readable CLI contract.
 */

namespace Daemonette.Tests {

    public void register_cli_schema_tests () {
        GLib.Test.add_func ("/cli/schema/structure", test_schema_structure);
        GLib.Test.add_func ("/cli/schema/commands_are_complete", test_schema_commands_complete);
    }

    private void test_schema_structure () {
        var schema = Cli.Schema.build ("9.9.9");
        assert_true (schema.get_string_member ("name") == "daemonettectl");
        assert_true (schema.get_string_member ("version") == "9.9.9");
        assert_true (schema.get_string_member ("protocol") == Ipc.PROTOCOL_VERSION);
        assert_true (schema.get_string_member ("socket") != "");
        assert_true (schema.get_array_member ("global_options").get_length () >= 10);
        assert_true (schema.get_array_member ("exit_codes").get_length () >= 9);
        assert_true (schema.get_array_member ("commands").get_length () >= 12);
    }

    private void test_schema_commands_complete () {
        var schema = Cli.Schema.build ("1.0.0");
        var commands = schema.get_array_member ("commands");
        foreach (var node in commands.get_elements ()) {
            var command = node.get_object ();
            string name = command.get_string_member ("name");
            assert_true (name != "");
            assert_true (command.get_string_member ("summary") != "");
            assert_true (command.get_string_member ("usage").has_prefix ("daemonettectl "));
            assert_true (command.has_member ("requires_daemon"));
            assert_true (command.has_member ("mutating"));

            var output = command.get_object_member ("output");
            assert_true (output.get_string_member ("human") != "");
            assert_true (output.get_string_member ("json") != "");
        }
    }
}
