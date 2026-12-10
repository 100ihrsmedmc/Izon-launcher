//! What installing mimalloc as the global allocator buys, measured in one process: the game's
//! own allocation pattern on the system heap and on mimalloc, on 1 and on every worker.
//! `cargo run --release -p horizon-threads --example alloc_bench`
//!
//! Two patterns, both from a chunk's life. `local`: small blocks of varying size, allocated,
//! written and freed by the thread that made them (world generation, meshing, the tick).
//! `hand-off`: blocks allocated by the workers and freed by another thread, as a mesh finished
//! on a worker and dropped where it was uploaded is; the system heap's free lists are shared by
//! the process and take a lock for it, mimalloc's are per thread with deferred frees.
use std::{
    alloc::{GlobalAlloc, Layout, System},
    hint::black_box,
    sync::mpsc,
    time::Instant,
};

/// Allocations per thread for `local`.
const OPS: usize = 2_000_000;
/// Blocks per thread for `hand-off`.
const HANDOFF: usize = 400_000;

/// 16 to 255 bytes: block states, vertices, entity boxes.
fn layout(i: usize) -> Layout {
    Layout::from_size_align(16 + (i * 37) % 240, 8).unwrap()
}

/// Nanoseconds per allocate-and-free, on `threads` threads at once.
fn local<A: GlobalAlloc + Sync>(allocator: &A, threads: usize) -> f64 {
    let start = Instant::now();
    std::thread::scope(|scope| {
        for _ in 0..threads {
            scope.spawn(|| {
                for i in 0..OPS {
                    let layout = layout(i);
                    // SAFETY: a layout with a nonzero size, written only while it is ours and
                    // freed with the same layout.
                    unsafe {
                        let block = allocator.alloc(layout);
                        if !block.is_null() {
                            block.write_bytes(1, layout.size());
                            black_box(block);
                            allocator.dealloc(block, layout);
                        }
                    }
                }
            });
        }
    });
    start.elapsed().as_nanos() as f64 / (OPS * threads) as f64
}

/// Nanoseconds per block freed on another thread than the one that allocated it.
fn hand_off<A: GlobalAlloc + Sync>(allocator: &A, threads: usize) -> f64 {
    let start = Instant::now();
    std::thread::scope(|scope| {
        // `Layout` is not `Send`; its two numbers are, and name the same block.
        let (tx, rx) = mpsc::channel::<(usize, usize)>();
        let consumer = scope.spawn(move || {
            let mut freed = 0;
            for (address, size) in rx {
                let layout = Layout::from_size_align(size, 8).unwrap();
                // SAFETY: a block this process allocated with this layout, freed once.
                unsafe { allocator.dealloc(address as *mut u8, layout) };
                freed += 1;
            }
            freed
        });
        for _ in 0..threads {
            let tx = tx.clone();
            scope.spawn(move || {
                for i in 0..HANDOFF {
                    let layout = layout(i);
                    // SAFETY: a layout with a nonzero size; the consumer frees it with the same.
                    let block = unsafe { allocator.alloc(layout) };
                    if !block.is_null() {
                        // SAFETY: the block is ours and this many bytes long.
                        unsafe { block.write_bytes(1, layout.size()) };
                        let _ = tx.send((block as usize, layout.size()));
                    }
                }
            });
        }
        drop(tx);
        assert_eq!(consumer.join().unwrap(), HANDOFF * threads);
    });
    start.elapsed().as_nanos() as f64 / (HANDOFF * threads) as f64
}

fn main() {
    let threads = std::thread::available_parallelism()
        .map_or(4, |n| n.get())
        .saturating_sub(1)
        .max(2);
    for count in [1, threads] {
        // The first runs warm the allocator's pages and the channel up.
        black_box(local(&System, count));
        black_box(local(&mimalloc::MiMalloc, count));
        black_box(hand_off(&System, count));
        black_box(hand_off(&mimalloc::MiMalloc, count));
        let system = local(&System, count);
        let mimalloc_local = local(&mimalloc::MiMalloc, count);
        let system_hand_off = hand_off(&System, count);
        let mimalloc_hand_off = hand_off(&mimalloc::MiMalloc, count);
        println!(
            "{count} thread(s): local system {system:.2} ns, mimalloc {mimalloc_local:.2} ns ({:+.0} %); \
             hand-off system {system_hand_off:.2} ns, mimalloc {mimalloc_hand_off:.2} ns ({:+.0} %)",
            (mimalloc_local / system - 1.0) * 100.0,
            (mimalloc_hand_off / system_hand_off - 1.0) * 100.0
        );
    }
}
