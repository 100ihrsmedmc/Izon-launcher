//! A bounded, in-memory cache of chunks that were just unloaded.
//!
//! The streaming code drops a column once it is past the render distance and
//! its data has been saved. Walking back over the same ground then generates
//! or reads the column again. This cache keeps clean columns (no unsaved edits,
//! entities or block entities) resident for a while, under a byte budget taken
//! from the process's memory headroom, and evicts the least recently used
//! column when the budget is exceeded.
//!
//! It is deliberately not the disk far-terrain summary cache (`lod::cache`):
//! entries here are full `Chunk`s that can go straight back into
//! `World::chunks`, and they die with the world or dimension that made them.

use crate::chunk::Chunk;
use crate::fast_hash::FxHashMap;
use std::collections::BTreeMap;

/// The default budget when the platform reports no memory headroom.
pub const DEFAULT_BUDGET: usize = 256 << 20;
/// Never cache less than this, even on a device that reports a tiny headroom.
pub const MIN_BUDGET: usize = 16 << 20;
/// Never cache more than this, whatever the platform reports.
pub const MAX_BUDGET: usize = 1 << 30;

/// The budget for this process: `HORIZON_LIVING_CACHE_MIB` when set, else a
/// fraction of the memory the process may still allocate, else
/// [`DEFAULT_BUDGET`].
pub fn default_budget() -> usize {
    if let Ok(mib) = std::env::var("HORIZON_LIVING_CACHE_MIB")
        && let Ok(mib) = mib.parse::<usize>()
    {
        return mib.saturating_mul(1 << 20).clamp(MIN_BUDGET, MAX_BUDGET);
    }
    match horizon_threads::memory_budget::headroom() {
        // A cache that could take an eighth of the remaining headroom is
        // useful; one that takes a third would push the game into jetsam.
        Some(headroom) => ((headroom / 8) as usize).clamp(MIN_BUDGET, MAX_BUDGET),
        None => DEFAULT_BUDGET,
    }
}

/// What a cached column costs: its sections and the column record itself.
pub fn chunk_bytes(chunk: &Chunk) -> usize {
    chunk.heap_bytes() + std::mem::size_of::<Chunk>()
}

struct Entry {
    chunk: Chunk,
    bytes: usize,
    used: u64,
}

/// A least-recently-used cache of chunks under a byte budget.
pub struct LivingCache {
    budget: usize,
    used: usize,
    clock: u64,
    entries: FxHashMap<(i32, i32), Entry>,
    /// `used` stamp -> key, for eviction without scanning every column.
    order: BTreeMap<u64, (i32, i32)>,
    evictions: u64,
    hits: u64,
    misses: u64,
}

impl LivingCache {
    pub fn new(budget: usize) -> Self {
        Self {
            budget: budget.max(1),
            used: 0,
            clock: 0,
            entries: FxHashMap::default(),
            order: BTreeMap::new(),
            evictions: 0,
            hits: 0,
            misses: 0,
        }
    }

    pub fn budget(&self) -> usize {
        self.budget
    }
    pub fn used(&self) -> usize {
        self.used
    }
    pub fn len(&self) -> usize {
        self.entries.len()
    }
    pub fn is_empty(&self) -> bool {
        self.entries.is_empty()
    }
    pub fn evictions(&self) -> u64 {
        self.evictions
    }
    pub fn hits(&self) -> u64 {
        self.hits
    }
    pub fn misses(&self) -> u64 {
        self.misses
    }

    /// Offers a clean, unloaded column. A column already cached is refreshed.
    pub fn insert(&mut self, chunk: Chunk) {
        let key = (chunk.x, chunk.z);
        let bytes = chunk_bytes(&chunk);
        if bytes > self.budget {
            return;
        }
        if let Some(old) = self.entries.remove(&key) {
            self.order.remove(&old.used);
            self.used -= old.bytes;
        }
        self.clock += 1;
        self.order.insert(self.clock, key);
        self.entries.insert(
            key,
            Entry {
                chunk,
                bytes,
                used: self.clock,
            },
        );
        self.used += bytes;
        self.evict_to_budget();
    }

    /// Takes a column back out, if it is still cached.
    pub fn take(&mut self, key: (i32, i32)) -> Option<Chunk> {
        let entry = self.entries.remove(&key)?;
        self.order.remove(&entry.used);
        self.used -= entry.bytes;
        self.hits += 1;
        Some(entry.chunk)
    }

    /// Takes every cached column within `radius` chunks of `center`, nearest
    /// first, for the streaming code to put back into the world.
    pub fn take_near(&mut self, center: (i32, i32), radius: i32) -> Vec<Chunk> {
        let mut keys: Vec<(i64, (i32, i32))> = self
            .entries
            .keys()
            .filter(|&&(x, z)| {
                (x - center.0).abs() <= radius && (z - center.1).abs() <= radius
            })
            .map(|&key| {
                let dx = i64::from(key.0 - center.0);
                let dz = i64::from(key.1 - center.1);
                (dx * dx + dz * dz, key)
            })
            .collect();
        keys.sort_unstable();
        if keys.is_empty() {
            self.misses += 1;
        }
        keys.into_iter()
            .filter_map(|(_, key)| self.take(key))
            .collect()
    }

    pub fn contains(&self, key: (i32, i32)) -> bool {
        self.entries.contains_key(&key)
    }

    /// The world or dimension changed: nothing cached belongs to the new one.
    pub fn clear(&mut self) {
        self.entries.clear();
        self.order.clear();
        self.used = 0;
    }

    /// Forgets columns matching `gone` (a block change, a server unload).
    pub fn invalidate(&mut self, gone: impl Fn((i32, i32)) -> bool) {
        let keys: Vec<_> = self
            .entries
            .keys()
            .copied()
            .filter(|&key| gone(key))
            .collect();
        for key in keys {
            if let Some(entry) = self.entries.remove(&key) {
                self.order.remove(&entry.used);
                self.used -= entry.bytes;
            }
        }
    }

    fn evict_to_budget(&mut self) {
        while self.used > self.budget {
            let Some((&stamp, &key)) = self.order.iter().next() else {
                break;
            };
            self.order.remove(&stamp);
            if let Some(entry) = self.entries.remove(&key) {
                self.used -= entry.bytes;
                self.evictions += 1;
            }
        }
    }
}

impl Default for LivingCache {
    fn default() -> Self {
        Self::new(default_budget())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn chunk(x: i32, z: i32) -> Chunk {
        Chunk::empty(x, z)
    }

    #[test]
    fn eviction_keeps_the_budget_and_drops_the_least_recently_used() {
        let a = chunk(0, 0);
        let bytes = chunk_bytes(&a);
        let mut cache = LivingCache::new(bytes * 2);
        cache.insert(a);
        cache.insert(chunk(1, 0));
        assert!(cache.take((0, 0)).is_some());
        cache.insert(chunk(0, 0));
        cache.insert(chunk(2, 0));
        assert!(!cache.contains((1, 0)));
        assert!(cache.contains((0, 0)));
        assert!(cache.contains((2, 0)));
        assert!(cache.used() <= cache.budget());
    }

    #[test]
    fn take_near_is_nearest_first_and_removes_the_columns() {
        let mut cache = LivingCache::new(DEFAULT_BUDGET);
        for (x, z) in [(3, 0), (0, 0), (1, 0), (40, 40)] {
            cache.insert(chunk(x, z));
        }
        let taken: Vec<_> = cache
            .take_near((0, 0), 4)
            .into_iter()
            .map(|c| (c.x, c.z))
            .collect();
        assert_eq!(taken, [(0, 0), (1, 0), (3, 0)]);
        assert!(cache.contains((40, 40)));
    }

    #[test]
    fn clear_and_invalidate_drop_their_columns() {
        let mut cache = LivingCache::new(DEFAULT_BUDGET);
        cache.insert(chunk(0, 0));
        cache.insert(chunk(5, 5));
        cache.invalidate(|(x, _)| x == 0);
        assert!(!cache.contains((0, 0)));
        assert!(cache.contains((5, 5)));
        cache.clear();
        assert!(cache.is_empty());
        assert_eq!(cache.used(), 0);
    }

    #[test]
    fn a_column_larger_than_the_budget_is_not_cached() {
        let mut cache = LivingCache::new(1);
        cache.insert(chunk(0, 0));
        assert!(cache.is_empty());
    }
}
