use super::*;

impl Streaming {
    /// Scan the ranges again on the next update. A band that stopped moving can
    /// wait on a missing column the exhausted scan no longer looks for; this is
    /// what pause/resume did by hand, without dropping the band.
    pub fn retry_generation(&mut self) {
        self.generation_scan.invalidate();
    }
    /// Queue generation for `keys` that are neither loaded nor already on their
    /// way (generating, decorated, finishing, or checked out for light or a save).
    /// Returns how many were queued. A worker can drop a proto chunk; without
    /// this, a band waits on it forever.
    pub fn ensure_generated(&mut self, world: &World, keys: &[(i32, i32)]) -> usize {
        let missing = missing_columns(keys, |(x, z)| {
            world.chunks.contains_key(&(x, z))
                || self.protos.contains_key(&(x, z))
                || self.generating.contains(&(x, z))
                || self.finishing.contains(&(x, z))
                || self.decorating_finals.contains(&(x, z))
                || self.light_views.contains_key(&(x, z))
        });
        for &(x, z) in &missing {
            self.generating.insert((x, z));
            self.submit(Some((x, z)), 0, Job::Generate(x, z));
        }
        missing.len()
    }
}

/// The columns to queue again: those `on_the_way` does not already cover.
fn missing_columns(
    keys: &[(i32, i32)],
    on_the_way: impl Fn((i32, i32)) -> bool,
) -> Vec<(i32, i32)> {
    keys.iter()
        .copied()
        .filter(|&key| !on_the_way(key))
        .collect()
}

#[cfg(test)]
mod tests {
    use super::missing_columns;

    #[test]
    fn a_band_requeues_only_columns_that_are_not_on_their_way() {
        let keys = [(0, 0), (1, 0), (2, 0), (3, 0)];
        let missing = missing_columns(&keys, |key| matches!(key, (1, 0) | (2, 0)));
        assert_eq!(missing, vec![(0, 0), (3, 0)]);
    }
}
