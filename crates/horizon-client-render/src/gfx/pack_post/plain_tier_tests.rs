//! The split at the shader view distance (`Renderer::render`): Horizon's plain pipelines write
//! the world's colour and depth only, so a pack whose programs read or write another buffer
//! shades the far sections from that buffer's clear value. `plain_tier_matches` is what keeps
//! the split to packs whose picture is the world's. The programs here are original and cut down.
use super::destination_tests::Fixture;
use super::*;
use std::io::{Cursor, Write};

const VERTEX: &str = "#version 120\nvoid main() { gl_Position = ftransform(); }\n";
const COLOUR: &str =
    "#version 120\n/* DRAWBUFFERS:0 */\nvoid main() { gl_FragData[0] = vec4(1.0); }\n";
const COLOUR_AND_GBUFFER: &str = "#version 120\n/* DRAWBUFFERS:01 */\nvoid main() { gl_FragData[0] = vec4(1.0); gl_FragData[1] = vec4(0.5); }\n";
const READS_GBUFFER: &str = "#version 120\nuniform sampler2D colortex1;\n/* DRAWBUFFERS:0 */\nvoid main() { gl_FragData[0] = texture2D(colortex1, vec2(0.5)); }\n";
const TONEMAPS_COLOUR: &str = "#version 120\nuniform sampler2D colortex0;\n/* DRAWBUFFERS:0 */\nvoid main() { gl_FragData[0] = texture2D(colortex0, vec2(0.5)) * 0.5; }\n";

/// Whether the split may draw the far sections with Horizon's plain pipelines for a pack of
/// `programs` (`(name, fragment source)`), each with `VERTEX`.
fn plain_tier(programs: &[(&str, &str)]) -> Option<bool> {
    let gpu = Fixture::new()?;
    let mut zip = zip::ZipWriter::new(Cursor::new(Vec::new()));
    for (name, source) in programs {
        for (ext, source) in [("vsh", VERTEX), ("fsh", *source)] {
            zip.start_file(
                format!("shaders/{name}.{ext}"),
                zip::write::SimpleFileOptions::default(),
            )
            .unwrap();
            zip.write_all(source.as_bytes()).unwrap();
        }
    }
    let pack =
        horizon_shaders::Pack::from_zip_bytes("plain-tier", zip.finish().unwrap().into_inner())
            .unwrap();
    let mut macros = horizon_shaders::Macros::standard();
    let (properties, _) = horizon_shaders::read_properties(&pack, &mut macros);
    let inputs = horizon_shaders::GameInputs {
        terrain: Some(Default::default()),
        terrain_one_pass: Some(Default::default()),
        ..Default::default()
    };
    let post = horizon_shaders::load_post(&pack, "", &properties, &macros, &inputs);
    let layouts: [Option<wgpu::VertexBufferLayout>; 0] = [];
    let geometry = Geometry {
        buffers: &layouts,
        table: None,
        depth_write: true,
        atlas: None,
        material_maps: false,
        ids: None,
        cull: true,
    };
    let post = gpu.build_with_terrain(post, Some(geometry));
    assert!(post.has_terrain(), "{:?}", post.notes);
    Some(post.plain_tier_matches())
}

#[test]
fn a_pack_that_reads_its_gbuffer_keeps_every_section_on_its_program() {
    // `composite` reads colortex1, which Horizon's plain pipelines never write: the far
    // sections would be shaded from its clear value.
    let Some(plain) = plain_tier(&[("gbuffers_terrain", COLOUR), ("composite", READS_GBUFFER)])
    else {
        return;
    };
    assert!(!plain);
}

#[test]
fn a_pack_that_writes_a_gbuffer_keeps_every_section_on_its_program() {
    // The terrain program writes colortex1: a far section drawn plain would leave it cleared.
    let Some(plain) = plain_tier(&[
        ("gbuffers_terrain", COLOUR_AND_GBUFFER),
        ("composite", COLOUR),
    ]) else {
        return;
    };
    assert!(!plain);
}

#[test]
fn a_pack_whose_picture_is_the_world_takes_the_plain_tier() {
    // Colour and depth are the whole picture: Horizon's plain pipelines draw it as the pack's.
    let Some(plain) = plain_tier(&[("gbuffers_terrain", COLOUR), ("composite", COLOUR)]) else {
        return;
    };
    assert!(plain);
}

/// A composite that samples the world colour and writes it back tonemaps every pixel it
/// covers: far sections drawn plain would be tonemapped a second time, or tinted by the
/// pack's grading. The split stays off for it.
#[test]
fn a_pack_whose_composite_reads_the_world_colour_keeps_every_section_on_its_program() {
    let Some(plain) = plain_tier(&[("gbuffers_terrain", COLOUR), ("composite", TONEMAPS_COLOUR)])
    else {
        return;
    };
    assert!(!plain);
}

/// The rule on its own, without a device: the plain tier writes colortex0 and reads nothing,
/// so no post program may sample any buffer and the terrain program may write only colortex0.
#[test]
fn nothing_may_be_read_and_only_the_world_colour_written() {
    let plain = plain_tier_matches;
    assert!(plain(0, 0), "a pack with no buffer at all");
    assert!(plain(0, 1), "the world colour written");
    assert!(!plain(1, 0), "the world colour read back by a composite");
    assert!(!plain(1, 1), "the world colour read and written");
    assert!(!plain(0b10, 0), "colortex1 read");
    assert!(!plain(0, 0b100), "colortex2 written");
    assert!(!plain(0b1000, 0b10), "either way");
}
