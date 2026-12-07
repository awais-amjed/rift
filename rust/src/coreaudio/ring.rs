//! A queue of samples between one ordinary thread and CoreAudio's real-time
//! one. Neither side locks or allocates once it is made: each sample is an
//! atomic, and each side only ever moves its own count on, so the real-time
//! side never waits on the other.

use std::sync::atomic::{AtomicI16, AtomicU64, Ordering};
use std::sync::Arc;

struct Shared {
    samples: Box<[AtomicI16]>,
    /// Samples ever written and ever read. They only grow; what is waiting is
    /// the difference.
    written: AtomicU64,
    read: AtomicU64,
}

impl Shared {
    fn waiting(&self) -> usize {
        let read = self.read.load(Ordering::Acquire);
        let written = self.written.load(Ordering::Acquire);
        written.saturating_sub(read) as usize
    }

    fn capacity(&self) -> usize {
        self.samples.len()
    }
}

/// The writing end. One per queue: it is not `Clone`.
pub(crate) struct Writer(Arc<Shared>);

/// The reading end. One per queue: it is not `Clone`.
pub(crate) struct Reader(Arc<Shared>);

/// A queue holding at most `capacity` samples (at least one).
pub(crate) fn ring(capacity: usize) -> (Writer, Reader) {
    let samples = (0..capacity.max(1)).map(|_| AtomicI16::new(0)).collect();
    let shared = Arc::new(Shared {
        samples,
        written: AtomicU64::new(0),
        read: AtomicU64::new(0),
    });
    (Writer(Arc::clone(&shared)), Reader(shared))
}

impl Writer {
    /// Queues as much of `from` as there is room for, from its start, and
    /// answers how many samples that was.
    pub(crate) fn push(&mut self, from: &[i16]) -> usize {
        let shared = &*self.0;
        let capacity = shared.capacity();
        let written = shared.written.load(Ordering::Relaxed);
        let read = shared.read.load(Ordering::Acquire);
        let free = capacity - (written - read) as usize;
        let count = from.len().min(free);
        let start = (written % capacity as u64) as usize;
        for (offset, &sample) in from[..count].iter().enumerate() {
            shared.samples[(start + offset) % capacity].store(sample, Ordering::Relaxed);
        }
        shared
            .written
            .store(written + count as u64, Ordering::Release);
        count
    }

    /// Samples waiting to be read.
    pub(crate) fn waiting(&self) -> usize {
        self.0.waiting()
    }

    /// Room for more, in samples.
    pub(crate) fn room(&self) -> usize {
        self.0.capacity() - self.0.waiting()
    }
}

impl Reader {
    /// Takes as many samples as are waiting and fit in `into`, from its start,
    /// and answers how many. Safe on a real-time thread.
    pub(crate) fn pop(&mut self, into: &mut [i16]) -> usize {
        let shared = &*self.0;
        let capacity = shared.capacity();
        let read = shared.read.load(Ordering::Relaxed);
        let written = shared.written.load(Ordering::Acquire);
        let count = into.len().min((written - read) as usize);
        let start = (read % capacity as u64) as usize;
        for (offset, sample) in into[..count].iter_mut().enumerate() {
            *sample = shared.samples[(start + offset) % capacity].load(Ordering::Relaxed);
        }
        shared.read.store(read + count as u64, Ordering::Release);
        count
    }

    /// Samples waiting to be read.
    pub(crate) fn waiting(&self) -> usize {
        self.0.waiting()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn what_goes_in_comes_out_in_order() {
        let (mut writer, mut reader) = ring(8);
        assert_eq!(writer.push(&[1, 2, 3]), 3);
        assert_eq!(writer.waiting(), 3);
        let mut out = [0; 2];
        assert_eq!(reader.pop(&mut out), 2);
        assert_eq!(out, [1, 2]);
        assert_eq!(reader.waiting(), 1);
    }

    #[test]
    fn a_full_queue_takes_only_what_fits() {
        let (mut writer, mut reader) = ring(4);
        assert_eq!(writer.push(&[1, 2, 3, 4, 5, 6]), 4);
        assert_eq!(writer.room(), 0);
        assert_eq!(writer.push(&[7]), 0);
        let mut out = [0; 8];
        assert_eq!(reader.pop(&mut out), 4);
        assert_eq!(out[..4], [1, 2, 3, 4]);
        assert_eq!(writer.room(), 4);
    }

    #[test]
    fn an_empty_queue_gives_nothing() {
        let (_writer, mut reader) = ring(4);
        let mut out = [9; 3];
        assert_eq!(reader.pop(&mut out), 0);
        assert_eq!(out, [9; 3]);
    }

    #[test]
    fn wraps_around_its_end() {
        let (mut writer, mut reader) = ring(5);
        let mut out = [0; 5];
        for round in 0..20_i16 {
            let samples = [round, round + 1, round + 2];
            assert_eq!(writer.push(&samples), 3);
            assert_eq!(reader.pop(&mut out), 3);
            assert_eq!(out[..3], samples);
        }
    }

    #[test]
    fn two_threads_lose_and_reorder_nothing() {
        let (mut writer, mut reader) = ring(64);
        const COUNT: i32 = 200_000;
        let feeding = std::thread::spawn(move || {
            let mut next = 0_i32;
            while next < COUNT {
                let chunk: Vec<i16> = (next..(next + 7).min(COUNT))
                    .map(|n| (n % 30_000) as i16)
                    .collect();
                let mut sent = 0;
                while sent < chunk.len() {
                    sent += writer.push(&chunk[sent..]);
                }
                next += chunk.len() as i32;
            }
        });
        let mut expected = 0_i32;
        let mut out = [0; 13];
        while expected < COUNT {
            let got = reader.pop(&mut out);
            for &sample in &out[..got] {
                assert_eq!(sample, (expected % 30_000) as i16);
                expected += 1;
            }
        }
        feeding.join().unwrap();
    }
}
