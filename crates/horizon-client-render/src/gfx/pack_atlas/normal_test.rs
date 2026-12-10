//! A shader pack's terrain program reads each face's own normal on the path a device with flat
//! draws runs - the iPad's: `gfx` forces flat draws on Metal - so a pack's lighting and its
//! shadow bias are not given one direction for every face.

use super::PackAtlas;
use crate::mesher::{TerrainVertex, UV_STEPS};

/// The four corners of a quad in the mesher's winding, `pos` in section space.
fn quad(pos: [[f32; 3]; 4]) -> Vec<TerrainVertex> {
    let uv = [[0u16, 0], [1 << 15, 0], [1 << 15, 1 << 15], [0, 1 << 15]];
    (0..4)
        .map(|i| TerrainVertex {
            pos: pos[i],
            uv: uv[i],
            layer: 0x8000,
            light: 0xF0 | 0x40 << 8,
            color: u32::MAX,
        })
        .collect()
}

#[test]
fn a_pack_reads_each_faces_own_normal() {
    let instance = crate::gfx::test_gpu::instance();
    let Ok(adapter) = pollster::block_on(instance.request_adapter(&Default::default())) else {
        return;
    };
    let (device, queue) = pollster::block_on(adapter.request_device(&Default::default())).unwrap();
    let texture = device.create_texture(&wgpu::TextureDescriptor {
        label: None,
        size: wgpu::Extent3d {
            width: 16,
            height: 16,
            depth_or_array_layers: 1,
        },
        mip_level_count: 1,
        sample_count: 1,
        dimension: wgpu::TextureDimension::D2,
        format: wgpu::TextureFormat::Rgba8Unorm,
        usage: wgpu::TextureUsages::TEXTURE_BINDING | wgpu::TextureUsages::COPY_SRC,
        view_formats: &[],
    });
    let mut encoder = device.create_command_encoder(&Default::default());
    let atlas = PackAtlas::new(&device, &mut encoder, &[texture], 1, 1, 16).unwrap();
    queue.submit([encoder.finish()]);
    // Wound as the mesher emits them, so each triangle's cross product points out of the block.
    let faces = [
        (
            "top",
            [[0., 1., 0.], [0., 1., 1.], [1., 1., 1.], [1., 1., 0.]],
            [0., 1., 0.],
        ),
        (
            "east",
            [[1., 0., 0.], [1., 1., 0.], [1., 1., 1.], [1., 0., 1.]],
            [1., 0., 0.],
        ),
        (
            "north",
            [[0., 0., 0.], [0., 1., 0.], [1., 1., 0.], [1., 0., 0.]],
            [0., 0., -1.],
        ),
        (
            "bottom",
            [[0., 0., 0.], [1., 0., 0.], [1., 0., 1.], [0., 0., 1.]],
            [0., -1., 0.],
        ),
    ];
    let mut failures = Vec::new();
    for (name, pos, want) in faces {
        let vertices = quad(pos);
        let page = bytemuck::cast_slice(&vertices);
        let normals = super::midpoint_test::sample_page(
            &device,
            &queue,
            &atlas,
            page,
            0..4,
            1.0 / UV_STEPS,
            [true, false],
            "vec4(gl_Normal, 0.0)",
        );
        for (corner, got) in normals.iter().enumerate() {
            let length: f32 = got[..3].iter().map(|v| v * v).sum::<f32>().sqrt();
            if (length - 1.0).abs() > 1e-3 {
                failures.push(format!("{name} corner {corner}: not a unit normal {got:?}"));
            } else if got[..3].iter().zip(want).any(|(a, b)| (a - b).abs() > 1e-3) {
                failures.push(format!("{name} corner {corner}: {got:?} != {want:?}"));
            }
        }
    }
    assert!(failures.is_empty(), "{}", failures.join("\n"));
}
