//! Ядро браузера «Super». Не знает ни про экран, ни про WebKit: принимает команды
//! в JSON и отдаёт снимок состояния. Один и тот же код работает в прототипе
//! (WebAssembly) и рассчитан на приложение для iPhone (статическая библиотека).

pub mod address;
pub mod blocker;
pub mod browser;
pub mod ffi;
pub mod omnibox;

pub use browser::Browser;
