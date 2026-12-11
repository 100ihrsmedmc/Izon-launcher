//! Gameplay and startup, above the reusable client library.
// No `#![recursion_limit]` or other inner attribute horizon-mixins doesn't know here: the
// launcher's horizon-mixins then rejects every native mod targeting this crate (#8169).
// `deny` rather than `forbid`: the iOS bridge's C call is the one allowed exception, scoped
// to `ios::send_mode` with an explicit `#[allow(unsafe_code)]`.
#![deny(unsafe_code)]
extern crate self as horizon_client;
pub use horizon_client_lib::*;
pub mod entry;
pub mod game;
mod horizon_look;
#[cfg(target_os = "ios")]
pub mod ios;
pub mod mod_api;
pub mod perf_log;

#[cfg(test)]
mod brewing_speed_load_tests;
#[cfg(test)]
mod living_death_tests;
