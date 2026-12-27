//! Save states. Each device has one `sync` function that both saves and
//! loads, so the two can't drift apart.

pub struct State<'a> {
    mode: Mode<'a>,
    failed: bool,
}

enum Mode<'a> {
    Save(Vec<u8>),
    Load { data: &'a [u8], at: usize },
}

impl<'a> State<'a> {
    pub fn saver() -> State<'static> {
        State { mode: Mode::Save(Vec::with_capacity(4 << 20)), failed: false }
    }
    pub fn loader(data: &'a [u8]) -> State<'a> {
        State { mode: Mode::Load { data, at: 0 }, failed: false }
    }
    pub fn loading(&self) -> bool {
        matches!(self.mode, Mode::Load { .. })
    }
    /// The saved bytes.
    pub fn finish(self) -> Vec<u8> {
        match self.mode {
            Mode::Save(v) => v,
            Mode::Load { .. } => Vec::new(),
        }
    }
    /// Whether everything asked for was there, and nothing was left over.
    pub fn complete(&self) -> bool {
        match &self.mode {
            Mode::Save(_) => true,
            Mode::Load { data, at } => !self.failed && *at == data.len(),
        }
    }
    pub fn fail(&mut self) {
        self.failed = true;
    }

    pub fn bytes(&mut self, b: &mut [u8]) {
        match &mut self.mode {
            Mode::Save(v) => v.extend_from_slice(b),
            Mode::Load { data, at } => match data.get(*at..*at + b.len()) {
                Some(s) => {
                    b.copy_from_slice(s);
                    *at += b.len();
                }
                None => self.failed = true,
            },
        }
    }

    /// A length, then that many bytes. `max` bounds what a damaged file can ask for.
    pub fn vec(&mut self, v: &mut Vec<u8>, max: usize) {
        let mut n = v.len() as u32;
        n.sync(self);
        if self.loading() {
            if self.failed || n as usize > max {
                self.failed = true;
                return;
            }
            v.resize(n as usize, 0);
        }
        self.bytes(v);
    }

    pub fn list<T: Sync + Default + Clone>(&mut self, v: &mut Vec<T>, max: usize) {
        let mut n = v.len() as u32;
        n.sync(self);
        if self.loading() {
            if self.failed || n as usize > max {
                self.failed = true;
                return;
            }
            v.resize(n as usize, T::default());
        }
        for x in v.iter_mut() {
            x.sync(self);
        }
    }

    pub fn deque<T: Sync + Default + Clone>(&mut self, q: &mut std::collections::VecDeque<T>, max: usize) {
        let mut v: Vec<T> = q.iter().cloned().collect();
        self.list(&mut v, max);
        if self.loading() {
            *q = v.into();
        }
    }
}

pub trait Sync {
    fn sync(&mut self, s: &mut State);
}

macro_rules! sync_int {
    ($($t:ty),*) => {$(
        impl Sync for $t {
            #[inline]
            fn sync(&mut self, s: &mut State) {
                let mut b = self.to_le_bytes();
                s.bytes(&mut b);
                if s.loading() && !s.failed { *self = <$t>::from_le_bytes(b); }
            }
        }
    )*};
}
sync_int!(u8, u16, u32, u64, i8, i16, i32, i64);

impl Sync for bool {
    fn sync(&mut self, s: &mut State) {
        let mut b = *self as u8;
        b.sync(s);
        *self = b != 0;
    }
}
impl Sync for usize {
    fn sync(&mut self, s: &mut State) {
        let mut b = *self as u64;
        b.sync(s);
        *self = b as usize;
    }
}
impl<T: Sync, const N: usize> Sync for [T; N] {
    fn sync(&mut self, s: &mut State) {
        for x in self.iter_mut() {
            x.sync(s);
        }
    }
}
impl<T: Sync + Default> Sync for Option<T> {
    fn sync(&mut self, s: &mut State) {
        let mut some = self.is_some();
        some.sync(s);
        if s.loading() {
            *self = some.then(T::default);
        }
        if let Some(x) = self {
            x.sync(s);
        }
    }
}
impl<A: Sync, B: Sync> Sync for (A, B) {
    fn sync(&mut self, s: &mut State) {
        self.0.sync(s);
        self.1.sync(s);
    }
}

/// `sync_fields!(Type { a, b, c })`: save and load those fields in order.
#[macro_export]
macro_rules! sync_fields {
    ($t:ty { $($f:ident),* $(,)? }) => {
        impl $crate::state::Sync for $t {
            fn sync(&mut self, s: &mut $crate::state::State) { $( $crate::state::Sync::sync(&mut self.$f, s); )* }
        }
    };
}
