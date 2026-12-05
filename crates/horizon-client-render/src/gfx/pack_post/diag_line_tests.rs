//! `HORIZON_PACK_DIAG`'s line, as a device run reads it: which program draws each part, and
//! whether the pack's sky shows at all.

use super::{Diag, diag_line};

fn diag() -> Diag<'static> {
    Diag {
        size: [1170, 2532],
        window: [1170, 2532],
        far: 2048.0,
        clear0: None,
        sky_color: [0.55, 0.7, 1.0],
        fog_color: [0.75, 0.86, 1.0],
        skybox: true,
        sky_blocked: false,
        end: false,
        shows_sky: true,
        hides_sky: true,
        hides_celestial: true,
        hides_clouds: true,
        terrain: Some("gbuffers_textured"),
        sky: Some("gbuffers_skybasic"),
        celestial: Some("gbuffers_skytextured"),
        lines: Some("gbuffers_basic"),
        clouds: Some("gbuffers_clouds"),
        post: vec!["composite", "composite1", "final"],
    }
}

#[test]
fn the_line_names_every_program_and_the_clear() {
    let line = diag_line(&diag());
    assert!(line.starts_with("pack diag: "), "{line}");
    // Sildur's Enhanced Default's load notes, as a device run reports them.
    assert!(
        line.contains("programs=terrain:gbuffers_textured sky:gbuffers_skybasic"),
        "{line}"
    );
    assert!(line.contains("celestial:gbuffers_skytextured"), "{line}");
    assert!(line.contains("clouds:gbuffers_clouds"), "{line}");
    assert!(
        line.contains("post=[\"composite\", \"composite1\", \"final\"]"),
        "{line}"
    );
    // No `colortex0ClearColor`: the world's background is the fog colour.
    assert!(line.contains("clear0=None"), "{line}");
    assert!(line.contains("far=2048 scale=1.000 corner=886.8"), "{line}");
    assert!(
        line.contains("shows_sky=true skybox=true blocked=false end=false"),
        "{line}"
    );
}

/// A part no program of the pack draws is a dash, not a silent absence: the game then draws
/// that part itself, so a shape there is Horizon's geometry, not the pack's shader.
#[test]
fn a_part_without_a_program_reads_as_a_dash() {
    let mut d = diag();
    d.sky = None;
    d.celestial = None;
    d.clouds = None;
    d.hides_sky = false;
    d.hides_clouds = false;
    let line = diag_line(&d);
    assert!(line.contains("sky:- celestial:-"), "{line}");
    assert!(line.contains("clouds:-"), "{line}");
    assert!(
        line.contains("hides=sky:false celestial:true clouds:false"),
        "{line}"
    );
}

/// Underwater and in the Nether the game draws no sky pass, so the pack's sky is not drawn
/// either: the line says which gate held it.
#[test]
fn the_sky_gates_are_named() {
    let mut d = diag();
    d.skybox = false;
    d.shows_sky = false;
    let line = diag_line(&d);
    assert!(line.contains("shows_sky=false skybox=false"), "{line}");
    d.skybox = true;
    d.sky_blocked = true;
    let line = diag_line(&d);
    assert!(
        line.contains("shows_sky=false skybox=true blocked=true"),
        "{line}"
    );
    d.sky_blocked = false;
    d.end = true;
    d.shows_sky = true;
    let line = diag_line(&d);
    assert!(
        line.contains("shows_sky=true skybox=true blocked=false end=true"),
        "{line}"
    );
}
