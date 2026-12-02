use extendr_api::prelude::*;

/// Return string `"Hello world!"` to R.
/// @param name A name to greet.
/// @export
#[extendr]
fn hello(name: String) -> String {
    format!("Hello {name}!")
}

/// A panic: extendr catches it (catch_unwind) and raises an R error.
/// @export
#[extendr]
fn rx_panic() -> i32 {
    panic!("rx_panic: boom")
}

/// A panic caught inside Rust by catch_unwind: TRUE when the unwinder works.
/// @export
#[extendr]
fn rx_catch() -> bool {
    std::panic::catch_unwind(|| -> i32 { panic!("rx_catch: inner") }).is_err()
}

// Macro to generate exports.
// This ensures exported functions are registered with R.
// See corresponding C code in `entrypoint.c`.
extendr_module! {
    mod rxtpl;
    fn hello;
    fn rx_panic;
    fn rx_catch;
}
