pub struct Cart {
    items: Vec<String>,
}

pub fn format_money(cents: i64) -> String {
    fn inner(value: i64) -> i64 {
        value
    }
    inner(cents).to_string()
}

fn to_cents(value: f64) -> i64 {
    (value * 100.0) as i64
}

pub(crate) fn crate_only() {}

pub(in crate::money) fn scoped() {}

pub const fn constant() -> i64 {
    1
}

pub async fn fetch_all() -> Vec<String> {
    Vec::new()
}

unsafe fn raw() {}

pub extern "C" fn exported() {}

extern fn default_abi() {}

pub const unsafe fn both() {}

fn generic<T: Clone>(value: T) -> T {
    value
}

impl Cart {
    pub fn save(&mut self, item: String) {
        self.items.push(item);
    }

    fn size(&self) -> usize {
        self.items.len()
    }
}

pub trait Store {
    fn load(&self) -> Vec<String>;
}

// fn commented() {}
const LABEL: &str = "fn quoted()";
pub static FN_COUNT: i64 = 0;
