// SPDX-License-Identifier: GPL-3.0-or-later

private void test_library_application_is_linked () {
    var application = new Kitsune.ValaApplication ();
    assert (application.application_id == Kitsune.ApplicationProfile.ID);
}

public int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/native-library/smoke", test_library_application_is_linked);
    return Test.run ();
}
