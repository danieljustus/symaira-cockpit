//! Feeds arbitrary bytes to the archive listing the Quick Look extension runs on any
//! file a user selects (issue #485). The listing must never panic past its boundary,
//! hang past its deadline or answer anything but the documented JSON shape.
#![no_main]

use std::io::Write;

use libfuzzer_sys::fuzz_target;

fuzz_target!(|data: &[u8]| {
    let Ok(mut file) = tempfile::NamedTempFile::new() else {
        return;
    };
    if file.write_all(data).and_then(|()| file.flush()).is_err() {
        return;
    }
    let Some(path) = file.path().to_str() else {
        return;
    };
    let value = symcockpit_ffi::list_archive(path, None);
    match value["ok"].as_bool() {
        Some(true) => assert!(
            value["entries"].is_array(),
            "ok listing without entries: {value}"
        ),
        Some(false) => assert!(
            value["error"].is_string(),
            "failure without error text: {value}"
        ),
        None => panic!("listing without an ok flag: {value}"),
    }
});
