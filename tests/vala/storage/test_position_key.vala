// SPDX-License-Identifier: GPL-3.0-or-later

private void test_position_key_fixture () {
    var root = StoreTest.parse_file (GLib.File.new_for_path (
        GLib.Path.build_filename (StoreTest.fixtures_directory (), "position-keys.json")));
    var keys = root.get_object ().get_array_member ("keys");
    for (uint index = 0; index < keys.get_length (); index++) {
        var entry = keys.get_object_element (index);
        var key = Kitsune.PositionKey.make (
            (int) entry.get_int_member ("release_id"), entry.get_double_member ("ordinal"));
        assert (key == entry.get_string_member ("key"));
    }
    var rounding = root.get_object ().get_array_member ("rounding");
    for (uint index = 0; index < rounding.get_length (); index++) {
        var entry = rounding.get_object_element (index);
        double actual = Kitsune.PositionKey.round_position (entry.get_double_member ("input"));
        if (actual != entry.get_double_member ("expected")) {
            GLib.Test.fail_printf ("round_position(%f) = %f, expected %f",
                entry.get_double_member ("input"), actual, entry.get_double_member ("expected"));
        }
    }
}

private void test_position_key_hardcoded () {
    assert (Kitsune.PositionKey.format_ordinal (1.0) == "1.0");
    assert (Kitsune.PositionKey.make (42, 1.0) == "42_1.0");
    assert (Kitsune.PositionKey.make (42, 2.5) == "42_2.5");
    // Non-dyadic shortest repr: g_ascii_dtostr (%.17g) would give
    // "0.10000000000000001" here and break Python key interop.
    assert (Kitsune.PositionKey.format_ordinal (0.1) == "0.1");
    assert (Kitsune.PositionKey.format_ordinal (1.1) == "1.1");
    assert (Kitsune.PositionKey.make (42, 0.1) == "42_0.1");
    // Python exponent thresholds: fixed for 1e-4 <= |x| < 1e16.
    assert (Kitsune.PositionKey.format_ordinal (0.0001) == "0.0001");
    assert (Kitsune.PositionKey.format_ordinal (0.00001) == "1e-05");
    assert (Kitsune.PositionKey.format_ordinal (1e15) == "1000000000000000.0");
    assert (Kitsune.PositionKey.format_ordinal (1e16) == "1e+16");
    assert (Kitsune.PositionKey.format_ordinal (9.999999999999998e15) == "9999999999999998.0");
    assert (Kitsune.PositionKey.format_ordinal (-0.0) == "-0.0");
    // Half-even on exact binary ties; below/above-tie values round by the
    // exact binary value, not by the decimal literal.
    assert (Kitsune.PositionKey.round_position (240.25) == 240.2);
    assert (Kitsune.PositionKey.round_position (-240.25) == -240.2);
    assert (Kitsune.PositionKey.round_position (120.55) == 120.5);
    assert (Kitsune.PositionKey.round_position (120.65) == 120.7);
    assert (Kitsune.PositionKey.round_position (0.05) == 0.1);
    // Integral doubles (|x| >= 2^52) round to themselves, as in Python;
    // their %.1f expansion would not fit the format buffer.
    assert (Kitsune.PositionKey.round_position (4503599627370496.0) == 4503599627370496.0);
    assert (Kitsune.PositionKey.round_position (1e300) == 1e300);
    assert (Kitsune.PositionKey.round_position (-1e300) == -1e300);
    double ordinal;
    assert (Kitsune.PositionKey.parse_ordinal ("1.0", out ordinal) && ordinal == 1.0);
    assert (Kitsune.PositionKey.parse_ordinal ("2.5", out ordinal) && ordinal == 2.5);
    assert (!Kitsune.PositionKey.parse_ordinal ("", out ordinal));
    assert (!Kitsune.PositionKey.parse_ordinal ("abc", out ordinal));
    assert (!Kitsune.PositionKey.parse_ordinal ("1.0x", out ordinal));
}

private void test_position_clock_subsecond () {
    var clock = new Kitsune.PositionClock ();
    double reference = GLib.get_real_time () / 1e6;
    double now = clock.now ();
    assert ((now - reference).abs () < 1.0);
    assert (now > 1700000000.0);
}

public int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/position-key/fixture", test_position_key_fixture);
    Test.add_func ("/position-key/hardcoded", test_position_key_hardcoded);
    Test.add_func ("/position-key/clock", test_position_clock_subsecond);
    return Test.run ();
}
