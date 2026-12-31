//! Состояние браузера и команды, которые его меняют.

use crate::address::{Engine, Intent, classify, host, is_web_url, origin};
use crate::blocker::Blocker;
use crate::omnibox::{Candidate, suggest};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use std::collections::BTreeSet;

const HISTORY_LIMIT: usize = 5_000;
const CLOSED_LIMIT: usize = 100;
const STEPS_LIMIT: usize = 50;
/// Длиннее в списках и на диске не храним: страница могла бы раздуть их до гигабайтов.
const URL_LIMIT: usize = 8_192;
const TITLE_LIMIT: usize = 300;
const HOUR: u64 = 3_600_000;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Kind {
    /// Видна во всех обычных пространствах.
    Essential,
    Pinned,
    Normal,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
struct Tab {
    id: u32,
    space: u32,
    kind: Kind,
    title: String,
    steps: Vec<String>,
    at: usize,
    /// Адрес, к которому возвращается закреплённая вкладка.
    home: Option<String>,
    used: u64,
}

impl Tab {
    fn url(&self) -> &str {
        &self.steps[self.at]
    }

    fn go(&mut self, url: String) {
        if self.url() == url {
            return;
        }
        self.steps.truncate(self.at + 1);
        self.steps.push(url);
        if self.steps.len() > STEPS_LIMIT {
            self.steps.remove(0);
        }
        self.at = self.steps.len() - 1;
        self.title = host(self.url());
    }

    /// Движок уже открыл страницу. Если это соседний шаг, человек пошёл назад или вперёд.
    fn land(&mut self, url: String) {
        if self.at > 0 && self.steps[self.at - 1] == url {
            self.at -= 1;
        } else if self.steps.get(self.at + 1) == Some(&url) {
            self.at += 1;
        } else {
            self.go(url);
        }
    }

    fn view(&self) -> Value {
        json!({
            "id": self.id, "kind": self.kind, "title": self.title, "url": self.url(),
            "host": host(self.url()), "back": self.at > 0, "forward": self.at + 1 < self.steps.len(),
            "away": self.home.as_deref().is_some_and(|h| h != self.url()), "used": self.used,
        })
    }
}

#[derive(Debug, Clone, Serialize, Deserialize)]
struct Space {
    id: u32,
    name: String,
    icon: String,
    hue: u16,
    #[serde(default)]
    private: bool,
    active: Option<u32>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
struct Visit {
    url: String,
    title: String,
    count: u32,
    last: u64,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
struct Closed {
    tab: Tab,
    index: usize,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
struct State {
    next: u32,
    space: u32,
    spaces: Vec<Space>,
    tabs: Vec<Tab>,
    closed: Vec<Closed>,
    history: Vec<Visit>,
    engine: Engine,
    shield: bool,
    /// Сайты, где человек сам выключил защиту.
    trusted: BTreeSet<String>,
}

#[derive(Debug)]
pub struct Browser {
    state: State,
    blocker: Blocker,
}

#[derive(Debug, Deserialize)]
struct Request {
    now: u64,
    #[serde(flatten)]
    command: Command,
}

#[derive(Debug, Deserialize)]
#[serde(tag = "do", rename_all = "snake_case")]
enum Command {
    View,
    /// Человек ввёл текст: `tab` пуст — откроется новая вкладка.
    Go {
        input: String,
        tab: Option<u32>,
    },
    /// Страница просит открыть ссылку.
    Open {
        url: String,
        #[serde(default)]
        background: bool,
    },
    /// Движок сообщает, что в вкладке открылась страница.
    Commit {
        tab: u32,
        url: String,
        title: String,
    },
    /// Страница сменила заголовок, посещением это не считается.
    Title {
        tab: u32,
        title: String,
    },
    Back {
        tab: u32,
    },
    Forward {
        tab: u32,
    },
    Home {
        tab: u32,
    },
    Close {
        tab: u32,
    },
    CloseAll,
    Reopen,
    Activate {
        tab: u32,
    },
    Start,
    Step {
        by: i32,
    },
    Keep {
        tab: u32,
        kind: Kind,
    },
    Move {
        tab: u32,
        space: u32,
        index: Option<usize>,
    },
    SpaceAdd {
        name: String,
        icon: String,
        hue: u16,
        #[serde(default)]
        private: bool,
    },
    SpaceEdit {
        space: u32,
        name: String,
        icon: String,
        hue: u16,
    },
    SpaceRemove {
        space: u32,
    },
    SpaceGo {
        space: u32,
    },
    Tidy {
        hours: u64,
    },
    ClearHistory,
    Engine {
        engine: Engine,
    },
    Shield {
        on: bool,
    },
    Trust {
        host: String,
        on: bool,
    },
    Filters {
        text: String,
    },
    Check {
        page: String,
        requests: Vec<Resource>,
    },
    Rules {
        limit: usize,
    },
    Suggest {
        text: String,
    },
    History {
        text: String,
    },
    Export,
    Import {
        data: Value,
    },
}

#[derive(Debug, Deserialize)]
struct Resource {
    url: String,
    kind: String,
}

type Outcome = Result<Value, &'static str>;

const NO_TAB: &str = "Такой вкладки нет";
const NO_SPACE: &str = "Такого пространства нет";

impl Default for Browser {
    fn default() -> Self {
        Self::new()
    }
}

impl Browser {
    pub fn new() -> Self {
        let space = |id, name: &str, icon: &str, hue| Space {
            id,
            name: name.into(),
            icon: icon.into(),
            hue,
            private: false,
            active: None,
        };
        Browser {
            state: State {
                next: 4,
                space: 1,
                spaces: vec![
                    space(1, "Личное", "wave", 200),
                    space(2, "Работа", "case", 35),
                    space(3, "Учёба", "book", 150),
                ],
                tabs: vec![],
                closed: vec![],
                history: vec![],
                engine: Engine::default(),
                shield: true,
                trusted: BTreeSet::new(),
            },
            blocker: Blocker::default(),
        }
    }

    pub fn call(&mut self, request: &[u8]) -> String {
        let reply = match serde_json::from_slice::<Request>(request) {
            Ok(r) => self.run(r.command, r.now),
            Err(e) => return json!({ "ok": false, "error": e.to_string() }).to_string(),
        };
        match reply {
            Ok(data) => json!({ "ok": true, "data": data, "view": self.view() }),
            Err(error) => json!({ "ok": false, "error": error, "view": self.view() }),
        }
        .to_string()
    }

    fn run(&mut self, command: Command, now: u64) -> Outcome {
        match command {
            Command::View => {}
            Command::Go { input, tab } => {
                if input.trim().is_empty() {
                    return Err("Пустой запрос");
                }
                let url = match classify(&input) {
                    Intent::Open(url) => url,
                    Intent::Search(query) => self.state.engine.search_url(&query),
                };
                match tab {
                    Some(id) => {
                        self.tab_mut(id)?.go(url);
                        self.activate(id, now)?;
                    }
                    None => {
                        let id = self.add_tab(url);
                        self.activate(id, now)?;
                    }
                }
            }
            Command::Open { url, background } => {
                if !is_web_url(&url) {
                    return Err("Такую ссылку открыть нельзя");
                }
                let id = self.add_tab(url);
                self.tab_mut(id)?.used = now;
                if !background {
                    self.activate(id, now)?;
                }
                return Ok(json!({ "tab": id }));
            }
            Command::Commit { tab, url, title } => self.commit(tab, url, title, now)?,
            Command::Title { tab, title } => self.rename(tab, title)?,
            Command::Back { tab } => {
                let tab = self.tab_mut(tab)?;
                tab.at = tab.at.checked_sub(1).ok_or("Назад идти некуда")?;
                tab.title = host(tab.url());
            }
            Command::Forward { tab } => {
                let tab = self.tab_mut(tab)?;
                if tab.at + 1 >= tab.steps.len() {
                    return Err("Вперёд идти некуда");
                }
                tab.at += 1;
                tab.title = host(tab.url());
            }
            Command::Home { tab } => {
                let tab = self.tab_mut(tab)?;
                let home = tab.home.clone().ok_or("Вкладка не закреплена")?;
                tab.go(home);
            }
            Command::Close { tab } => self.close(tab, now)?,
            Command::CloseAll => {
                let space = self.state.space;
                let ids: Vec<u32> = self
                    .state
                    .tabs
                    .iter()
                    .filter(|t| t.space == space && t.kind == Kind::Normal)
                    .map(|t| t.id)
                    .collect();
                // С конца, чтобы «вернуть» восстанавливало вкладки в прежнем порядке.
                for id in ids.iter().rev() {
                    self.remove(*id);
                }
                return Ok(json!({ "closed": ids.len() }));
            }
            Command::Reopen => {
                let Closed { mut tab, index } =
                    self.state.closed.pop().ok_or("Закрытых вкладок нет")?;
                if !self
                    .state
                    .spaces
                    .iter()
                    .any(|s| s.id == tab.space && !s.private)
                {
                    tab.space = self
                        .state
                        .spaces
                        .iter()
                        .find(|s| !s.private)
                        .ok_or(NO_SPACE)?
                        .id;
                }
                let (id, space) = (tab.id, tab.space);
                self.state
                    .tabs
                    .insert(index.min(self.state.tabs.len()), tab);
                self.state.space = space;
                self.activate(id, now)?;
            }
            Command::Activate { tab } => self.activate(tab, now)?,
            Command::Start => self.current().active = None,
            Command::Step { by } => {
                let order = self.order(self.state.space);
                let active = self.current().active;
                let at = order
                    .iter()
                    .position(|id| Some(*id) == active)
                    .ok_or("Нет открытой вкладки")?;
                let next = usize::try_from(at as i64 + i64::from(by))
                    .ok()
                    .and_then(|i| order.get(i).copied());
                self.activate(next.ok_or("Дальше вкладок нет")?, now)?;
            }
            Command::Keep { tab, kind } => self.keep(tab, kind)?,
            Command::Move { tab, space, index } => self.relocate(tab, space, index)?,
            Command::SpaceAdd {
                name,
                icon,
                hue,
                private,
            } => {
                let name = clean_name(&name)?;
                let id = self.id();
                self.state.spaces.push(Space {
                    id,
                    name,
                    icon,
                    hue: hue % 360,
                    private,
                    active: None,
                });
                self.state.space = id;
                return Ok(json!({ "space": id }));
            }
            Command::SpaceEdit {
                space,
                name,
                icon,
                hue,
            } => {
                let name = clean_name(&name)?;
                let space = self
                    .state
                    .spaces
                    .iter_mut()
                    .find(|s| s.id == space)
                    .ok_or(NO_SPACE)?;
                (space.name, space.icon, space.hue) = (name, icon, hue % 360);
            }
            Command::SpaceRemove { space } => self.remove_space(space)?,
            Command::SpaceGo { space } => {
                self.space(space)?;
                self.state.space = space;
            }
            Command::Tidy { hours } => return Ok(json!({ "tidied": self.tidy(hours, now) })),
            Command::ClearHistory => {
                self.state.history.clear();
                self.state.closed.clear();
            }
            Command::Engine { engine } => self.state.engine = engine,
            Command::Shield { on } => self.state.shield = on,
            Command::Trust { host, on } => {
                if on {
                    self.state.trusted.insert(host);
                } else {
                    self.state.trusted.remove(&host);
                }
            }
            Command::Filters { text } => {
                self.blocker = Blocker::parse(&text);
                return Ok(
                    json!({ "rules": self.blocker.len(), "skipped": self.blocker.skipped() }),
                );
            }
            Command::Check { page, requests } => {
                let on = self.state.shield && !self.state.trusted.contains(&host(&page));
                let blocked: Vec<bool> = requests
                    .iter()
                    .map(|r| on && self.blocker.check(&r.url, &page, &r.kind))
                    .collect();
                let hidden = if on {
                    self.blocker.hidden(&page)
                } else {
                    vec![]
                };
                return Ok(json!({ "blocked": blocked, "hidden": hidden }));
            }
            Command::Rules { limit } => {
                if !self.state.shield {
                    return Ok(json!([]));
                }
                let trusted: Vec<String> = self.state.trusted.iter().cloned().collect();
                return Ok(Value::Array(self.blocker.webkit_rules(&trusted, limit)));
            }
            Command::Suggest { text } => return Ok(self.suggest(&text, now)),
            Command::History { text } => return Ok(self.history(&text)),
            Command::Export => return Ok(self.export()),
            Command::Import { data } => {
                let state: State =
                    serde_json::from_value(data).map_err(|_| "Не удалось прочитать данные")?;
                self.state = repair(state).ok_or("Данные повреждены")?;
            }
        }
        Ok(Value::Null)
    }

    fn id(&mut self) -> u32 {
        let id = self.state.next;
        self.state.next += 1;
        id
    }

    fn space(&self, id: u32) -> Result<&Space, &'static str> {
        self.state
            .spaces
            .iter()
            .find(|s| s.id == id)
            .ok_or(NO_SPACE)
    }

    fn current(&mut self) -> &mut Space {
        let id = self.state.space;
        self.state
            .spaces
            .iter_mut()
            .find(|s| s.id == id)
            .expect("текущее пространство существует")
    }

    fn tab(&self, id: u32) -> Result<&Tab, &'static str> {
        self.state.tabs.iter().find(|t| t.id == id).ok_or(NO_TAB)
    }

    fn tab_mut(&mut self, id: u32) -> Result<&mut Tab, &'static str> {
        self.state
            .tabs
            .iter_mut()
            .find(|t| t.id == id)
            .ok_or(NO_TAB)
    }

    fn is_private(&self, space: u32) -> bool {
        self.space(space).is_ok_and(|s| s.private)
    }

    fn sees(&self, space: u32, tab: &Tab) -> bool {
        match tab.kind {
            Kind::Essential => !self.is_private(space),
            _ => tab.space == space,
        }
    }

    fn group(&self, space: u32, kind: Kind) -> impl Iterator<Item = &Tab> {
        self.state
            .tabs
            .iter()
            .filter(move |t| t.kind == kind && self.sees(space, t))
    }

    /// Порядок, в котором вкладки листаются свайпом.
    fn order(&self, space: u32) -> Vec<u32> {
        [Kind::Essential, Kind::Pinned, Kind::Normal]
            .into_iter()
            .flat_map(|kind| self.group(space, kind).map(|t| t.id))
            .collect()
    }

    /// Новая вкладка встаёт сразу после текущей обычной, иначе в конец.
    fn add_tab(&mut self, url: String) -> u32 {
        let id = self.id();
        let space = self.state.space;
        let active = self.current().active;
        let index = self
            .state
            .tabs
            .iter()
            .position(|t| Some(t.id) == active && t.kind == Kind::Normal)
            .map_or(self.state.tabs.len(), |i| i + 1);
        let title = host(&url);
        let tab = Tab {
            id,
            space,
            kind: Kind::Normal,
            title,
            steps: vec![url],
            at: 0,
            home: None,
            used: 0,
        };
        self.state.tabs.insert(index, tab);
        id
    }

    fn activate(&mut self, id: u32, now: u64) -> Result<(), &'static str> {
        let tab = self.tab(id)?;
        let space = if self.sees(self.state.space, tab) {
            self.state.space
        } else {
            tab.space
        };
        self.tab_mut(id)?.used = now;
        self.state.space = space;
        self.current().active = Some(id);
        Ok(())
    }

    fn commit(
        &mut self,
        id: u32,
        url: String,
        title: String,
        now: u64,
    ) -> Result<(), &'static str> {
        if !is_web_url(&url) {
            return Err("Такую ссылку открыть нельзя");
        }
        let url = if url.len() > URL_LIMIT {
            origin(&url)
        } else {
            url
        };
        let tab = self.tab_mut(id)?;
        if tab.url() != url {
            tab.land(url.clone());
        }
        let title = match clean_title(&title) {
            title if title.is_empty() => host(&url),
            title => title,
        };
        tab.title = title.clone();
        let space = tab.space;
        if self.is_private(space) {
            return Ok(());
        }
        let history = &mut self.state.history;
        let mut visit = match history.iter().position(|v| v.url == url) {
            Some(i) => history.remove(i),
            None => Visit {
                url,
                title: String::new(),
                count: 0,
                last: 0,
            },
        };
        visit.title = title;
        visit.count += 1;
        visit.last = now;
        history.push(visit);
        if history.len() > HISTORY_LIMIT {
            history.remove(0);
        }
        Ok(())
    }

    fn rename(&mut self, id: u32, title: String) -> Result<(), &'static str> {
        let title = clean_title(&title);
        if title.is_empty() {
            return Ok(());
        }
        let tab = self.tab_mut(id)?;
        tab.title = title.clone();
        let (url, space) = (tab.url().to_string(), tab.space);
        if !self.is_private(space)
            && let Some(visit) = self.state.history.iter_mut().rev().find(|v| v.url == url)
        {
            visit.title = title;
        }
        Ok(())
    }

    /// Закреплённая вкладка не исчезает: возвращается на свой адрес и засыпает.
    fn close(&mut self, id: u32, now: u64) -> Result<(), &'static str> {
        let tab = self.tab(id)?;
        if tab.kind == Kind::Normal {
            if let Some(next) = self.remove(id) {
                self.activate(next, now)?;
            }
            return Ok(());
        }
        let tab = self.tab_mut(id)?;
        if let Some(home) = tab.home.clone() {
            tab.title = if tab.url() == home {
                tab.title.clone()
            } else {
                host(&home)
            };
            tab.steps = vec![home];
            tab.at = 0;
        }
        for space in self
            .state
            .spaces
            .iter_mut()
            .filter(|s| s.active == Some(id))
        {
            space.active = None;
        }
        Ok(())
    }

    /// Убирает вкладку. Возвращает соседку, если закрыли активную в текущем пространстве.
    fn remove(&mut self, id: u32) -> Option<u32> {
        let index = self.state.tabs.iter().position(|t| t.id == id)?;
        let space = self.state.tabs[index].space;
        let group: Vec<u32> = self
            .group(space, self.state.tabs[index].kind)
            .map(|t| t.id)
            .collect();
        let at = group.iter().position(|t| *t == id)?;
        let next = group
            .get(at + 1)
            .or_else(|| at.checked_sub(1).and_then(|i| group.get(i)))
            .copied();
        let tab = self.state.tabs.remove(index);
        if !self.is_private(space) {
            self.state.closed.push(Closed { tab, index });
            if self.state.closed.len() > CLOSED_LIMIT {
                self.state.closed.remove(0);
            }
        }
        let mut follow = None;
        for s in self
            .state
            .spaces
            .iter_mut()
            .filter(|s| s.active == Some(id))
        {
            s.active = if s.id == space { next } else { None };
            if s.id == self.state.space {
                follow = s.active;
            }
        }
        follow
    }

    fn keep(&mut self, id: u32, kind: Kind) -> Result<(), &'static str> {
        let tab = self.tab(id)?;
        if kind == Kind::Essential && self.is_private(tab.space) {
            return Err("Приватную вкладку нельзя показать везде");
        }
        let was = tab.kind;
        let current = self.state.space;
        let mut tab = self.take(id);
        if was == Kind::Essential && kind != Kind::Essential {
            // Открепили в этом пространстве — здесь вкладка и остаётся.
            if !self.is_private(current) {
                tab.space = current;
            }
            for s in self
                .state
                .spaces
                .iter_mut()
                .filter(|s| s.id != tab.space && s.active == Some(id))
            {
                s.active = None;
            }
        }
        tab.home = (kind != Kind::Normal).then(|| tab.url().to_string());
        tab.kind = kind;
        self.state.tabs.push(tab);
        Ok(())
    }

    fn take(&mut self, id: u32) -> Tab {
        let index = self
            .state
            .tabs
            .iter()
            .position(|t| t.id == id)
            .expect("вкладка проверена выше");
        self.state.tabs.remove(index)
    }

    fn relocate(&mut self, id: u32, space: u32, index: Option<usize>) -> Result<(), &'static str> {
        let (from, kind) = self.tab(id).map(|t| (t.space, t.kind))?;
        self.space(space)?;
        if kind == Kind::Essential && self.is_private(space) {
            return Err("Приватную вкладку нельзя показать везде");
        }
        if self.is_private(from) != self.is_private(space) {
            return Err("Между приватным и обычным пространством вкладки не переносятся");
        }
        let mut tab = self.take(id);
        tab.space = space;
        let group: Vec<u32> = self.group(space, kind).map(|t| t.id).collect();
        let before = index.and_then(|i| group.get(i)).copied();
        let at = before
            .and_then(|b| self.state.tabs.iter().position(|t| t.id == b))
            .unwrap_or(self.state.tabs.len());
        self.state.tabs.insert(at, tab);
        if from != space && kind != Kind::Essential {
            for s in self
                .state
                .spaces
                .iter_mut()
                .filter(|s| s.id == from && s.active == Some(id))
            {
                s.active = None;
            }
        }
        Ok(())
    }

    fn remove_space(&mut self, id: u32) -> Result<(), &'static str> {
        let private = self.space(id)?.private;
        let Some(heir) = self
            .state
            .spaces
            .iter()
            .find(|s| s.id != id && !s.private)
            .map(|s| s.id)
        else {
            return Err("Последнее пространство удалить нельзя");
        };
        if !private {
            // Закреплённое не теряем: вкладки «для всех» переезжают, остальное можно вернуть.
            for tab in self
                .state
                .tabs
                .iter_mut()
                .filter(|t| t.space == id && t.kind == Kind::Essential)
            {
                tab.space = heir;
            }
        }
        let ids: Vec<u32> = self
            .state
            .tabs
            .iter()
            .filter(|t| t.space == id)
            .map(|t| t.id)
            .collect();
        for tab in ids.iter().rev() {
            self.remove(*tab);
        }
        self.state.spaces.retain(|s| s.id != id);
        if self.state.space == id {
            self.state.space = heir;
        }
        Ok(())
    }

    /// Убирает обычные вкладки, к которым давно не возвращались.
    fn tidy(&mut self, hours: u64, now: u64) -> usize {
        let old: Vec<u32> = self
            .state
            .tabs
            .iter()
            .filter(|t| {
                t.kind == Kind::Normal
                    && !self.is_private(t.space)
                    && !self.state.spaces.iter().any(|s| s.active == Some(t.id))
                    && now.saturating_sub(t.used) >= hours.saturating_mul(HOUR)
            })
            .map(|t| t.id)
            .collect();
        for id in old.iter().rev() {
            self.remove(*id);
        }
        old.len()
    }

    fn suggest(&self, text: &str, now: u64) -> Value {
        let state = &self.state;
        let visits = |url: &str| {
            state
                .history
                .iter()
                .find(|v| v.url == url)
                .map_or(0, |v| v.count)
        };
        let mut list: Vec<Candidate> = state
            .tabs
            .iter()
            // Приватные вкладки видны только из своего пространства.
            .filter(|t| t.space == state.space || !self.is_private(t.space))
            .map(|t| Candidate {
                tab: Some(t.id),
                title: &t.title,
                url: t.url(),
                visits: visits(t.url()),
                last: t.used,
            })
            .collect();
        list.extend(state.history.iter().map(|v| Candidate {
            tab: None,
            title: &v.title,
            url: &v.url,
            visits: v.count,
            last: v.last,
        }));
        json!(suggest(text, &list, now, 7))
    }

    fn history(&self, text: &str) -> Value {
        let query = text.trim().to_lowercase();
        let found = self
            .state
            .history
            .iter()
            .rev()
            .filter(|v| {
                v.title.to_lowercase().contains(&query) || v.url.to_lowercase().contains(&query)
            })
            .take(200)
            .map(
                |v| json!({ "title": v.title, "url": v.url, "host": host(&v.url), "last": v.last }),
            );
        Value::Array(found.collect())
    }

    /// Всё, что можно записать на диск. Приватного здесь нет.
    fn export(&self) -> Value {
        let mut state = self.state.clone();
        state.tabs.retain(|t| !self.is_private(t.space));
        state.spaces.retain(|s| !s.private);
        if self.is_private(state.space) {
            state.space = state.spaces.first().map_or(0, |s| s.id);
        }
        json!(state)
    }

    fn view(&self) -> Value {
        let state = &self.state;
        let list = |space: u32, kind| self.group(space, kind).map(Tab::view).collect::<Vec<_>>();
        let spaces: Vec<Value> = state
            .spaces
            .iter()
            .map(|s| {
                json!({
                    "id": s.id, "name": s.name, "icon": s.icon, "hue": s.hue, "private": s.private,
                    "active": s.active, "essentials": list(s.id, Kind::Essential),
                    "pinned": list(s.id, Kind::Pinned), "tabs": list(s.id, Kind::Normal),
                })
            })
            .collect();
        let active = self
            .space(state.space)
            .ok()
            .and_then(|s| s.active)
            .and_then(|id| self.tab(id).ok());
        json!({
            "space": state.space, "spaces": spaces, "active": active.map(Tab::view),
            "closed": state.closed.iter().rev().take(20)
                .map(|c| json!({ "title": c.tab.title, "host": host(c.tab.url()) })).collect::<Vec<_>>(),
            "engine": state.engine, "shield": state.shield, "trusted": state.trusted,
        })
    }
}

fn clean_title(title: &str) -> String {
    title.trim().chars().take(TITLE_LIMIT).collect()
}

fn clean_name(name: &str) -> Result<String, &'static str> {
    let name: String = name.trim().chars().take(24).collect();
    if name.is_empty() {
        Err("Назовите пространство")
    } else {
        Ok(name)
    }
}

/// Сохранённым данным не доверяем: чиним связи, а при пустоте отказываемся.
fn repair(mut state: State) -> Option<State> {
    state.spaces.retain(|s| !s.private);
    let mut seen = BTreeSet::new();
    state.spaces.retain(|s| seen.insert(s.id));
    let first = state.spaces.first()?.id;
    let mut seen = BTreeSet::new();
    state.tabs.retain(|t| {
        t.at < t.steps.len() && t.steps.iter().all(|u| is_web_url(u)) && seen.insert(t.id)
    });
    state.closed.retain(|c| {
        c.tab.at < c.tab.steps.len()
            && c.tab.steps.iter().all(|u| is_web_url(u))
            && seen.insert(c.tab.id)
    });
    let spaces: BTreeSet<u32> = state.spaces.iter().map(|s| s.id).collect();
    for tab in state.tabs.iter_mut().filter(|t| !spaces.contains(&t.space)) {
        tab.space = first;
    }
    if !spaces.contains(&state.space) {
        state.space = first;
    }
    for space in &mut state.spaces {
        let ok = |id| {
            state
                .tabs
                .iter()
                .any(|t| t.id == id && (t.space == space.id || t.kind == Kind::Essential))
        };
        space.active = space.active.filter(|id| ok(*id));
    }
    let top = seen.iter().chain(&spaces).max().copied().unwrap_or(0);
    state.next = state.next.max(top.checked_add(1)?);
    Some(state)
}

#[cfg(test)]
mod tests {
    use super::*;

    struct Bench(Browser, u64);

    impl Bench {
        fn new() -> Self {
            Bench(Browser::new(), 1_000)
        }

        fn raw(&mut self, mut request: Value) -> Value {
            self.1 += 1;
            request["now"] = json!(self.1);
            serde_json::from_str(&self.0.call(request.to_string().as_bytes())).unwrap()
        }

        fn ok(&mut self, request: Value) -> Value {
            let reply = self.raw(request.clone());
            assert_eq!(reply["ok"], true, "{request} → {reply}");
            reply
        }

        fn open(&mut self, name: &str) -> u64 {
            let url = format!("https://{name}.example/");
            let id = self.ok(json!({"do": "open", "url": url}))["data"]["tab"]
                .as_u64()
                .unwrap();
            self.ok(json!({"do": "commit", "tab": id, "url": url, "title": name}));
            id
        }

        fn titles(&mut self, group: &str) -> Vec<String> {
            let view = self.ok(json!({"do": "view"}))["view"].clone();
            let space = view["spaces"]
                .as_array()
                .unwrap()
                .iter()
                .find(|s| s["id"] == view["space"])
                .unwrap()
                .clone();
            space[group]
                .as_array()
                .unwrap()
                .iter()
                .map(|t| t["title"].as_str().unwrap().into())
                .collect()
        }

        fn active(&mut self) -> Value {
            self.ok(json!({"do": "view"}))["view"]["active"]["title"].clone()
        }
    }

    #[test]
    fn navigation_keeps_its_own_steps() {
        let mut b = Bench::new();
        let id = b.open("a");
        b.ok(json!({"do": "go", "input": "b.example", "tab": id}));
        b.ok(json!({"do": "back", "tab": id}));
        let view = b.ok(json!({"do": "forward", "tab": id}))["view"].clone();
        assert_eq!(view["active"]["url"], "https://b.example/");
        b.ok(json!({"do": "back", "tab": id}));
        let view = b.ok(json!({"do": "go", "input": "c.example", "tab": id}))["view"].clone();
        assert_eq!(view["active"]["forward"], false);
        assert_eq!(b.raw(json!({"do": "forward", "tab": id}))["ok"], false);
    }

    #[test]
    fn engine_history_moves_steps_instead_of_growing() {
        let mut b = Bench::new();
        let id = b.open("a");
        for name in ["b", "c", "b", "a", "b"] {
            let url = format!("https://{name}.example/");
            b.ok(json!({"do": "commit", "tab": id, "url": url, "title": name}));
        }
        let tab = b.ok(json!({"do": "view"}))["view"]["active"].clone();
        assert_eq!(
            (&tab["back"], &tab["forward"]),
            (&json!(true), &json!(true))
        );
        assert_eq!(b.0.state.tabs[0].steps.len(), 3);
    }

    #[test]
    fn late_title_updates_tab_and_history_without_a_visit() {
        let mut b = Bench::new();
        let id = b.open("a");
        b.ok(json!({"do": "title", "tab": id, "title": " Новое имя "}));
        assert_eq!(b.active(), "Новое имя");
        assert_eq!(b.0.state.history[0].title, "Новое имя");
        assert_eq!(b.0.state.history[0].count, 1);
        b.ok(json!({"do": "title", "tab": id, "title": ""}));
        assert_eq!(b.active(), "Новое имя");
    }

    #[test]
    fn pages_cannot_open_scripts() {
        let mut b = Bench::new();
        assert_eq!(
            b.raw(json!({"do": "open", "url": "javascript:alert(1)"}))["ok"],
            false
        );
        let id = b.open("a");
        assert_eq!(
            b.raw(json!({"do": "commit", "tab": id, "url": "data:text/html,x", "title": ""}))["ok"],
            false
        );
    }

    /// Если ядро не примет адрес открытой страницы, в строке останется прежний сайт:
    /// поддельная страница выглядела бы как настоящая.
    #[test]
    fn address_always_follows_the_page() {
        for (url, shown) in [
            ("https://log_in.evil.example/", "log_in.evil.example"),
            ("https://evil.example./", "evil.example."),
            ("https://-evil-.example/", "-evil-.example"),
            ("https://bank.example@evil.example/", "evil.example"),
            ("https://bank.example:x@evil.example:8443/a", "evil.example"),
            ("https://[2001:db8::1]/", "[2001:db8::1]"),
            ("http://[2001:db8::1]:8080/", "[2001:db8::1]"),
            ("http://router/", "router"),
        ] {
            let mut b = Bench::new();
            let tab = b.open("bank");
            let reply =
                b.raw(json!({"do": "commit", "tab": tab, "url": url, "title": "Вход в банк"}));
            assert_eq!(reply["view"]["active"]["host"], shown, "{url} → {reply}");
        }
    }

    /// Страница не должна раздувать сохранённые данные: с ними браузер запускается.
    #[test]
    fn pages_cannot_bloat_the_state() {
        let mut b = Bench::new();
        let tab = b.open("evil");
        for i in 0..60 {
            let url = format!("https://evil.example/{i}?{}", "a".repeat(500_000));
            b.ok(json!({"do": "commit", "tab": tab, "url": url, "title": "б".repeat(500_000)}));
        }
        let state = b.ok(json!({"do": "export"}))["data"].to_string();
        assert!(state.len() < 200_000, "{}", state.len());
        assert_eq!(
            b.ok(json!({"do": "view"}))["view"]["active"]["host"],
            "evil.example"
        );
    }

    #[test]
    fn close_picks_a_neighbour_and_reopen_restores_place() {
        let mut b = Bench::new();
        b.open("a");
        let middle = b.open("b");
        b.open("c");
        b.ok(json!({"do": "activate", "tab": middle}));
        b.ok(json!({"do": "close", "tab": middle}));
        assert_eq!(b.active(), "c");
        b.ok(json!({"do": "reopen"}));
        assert_eq!(b.titles("tabs"), ["a", "b", "c"]);
        assert_eq!(b.active(), "b");
    }

    #[test]
    fn close_all_comes_back_in_order() {
        let mut b = Bench::new();
        for name in ["a", "b", "c"] {
            b.open(name);
        }
        b.ok(json!({"do": "close_all"}));
        assert_eq!(b.active(), Value::Null);
        for _ in 0..3 {
            b.ok(json!({"do": "reopen"}));
        }
        assert_eq!(b.titles("tabs"), ["a", "b", "c"]);
    }

    #[test]
    fn pinned_tabs_survive_close() {
        let mut b = Bench::new();
        let id = b.open("a");
        b.ok(json!({"do": "keep", "tab": id, "kind": "pinned"}));
        b.ok(json!({"do": "go", "input": "b.example", "tab": id}));
        let reply = b.ok(json!({"do": "close", "tab": id}));
        let tab = &reply["view"]["spaces"][0]["pinned"][0];
        assert_eq!(tab["url"], "https://a.example/");
        assert_eq!(reply["view"]["active"], Value::Null);
    }

    #[test]
    fn essentials_show_everywhere_but_private() {
        let mut b = Bench::new();
        let id = b.open("a");
        b.ok(json!({"do": "keep", "tab": id, "kind": "essential"}));
        b.ok(json!({"do": "space_go", "space": 2}));
        assert_eq!(b.titles("essentials"), ["a"]);
        b.ok(json!({"do": "activate", "tab": id}));
        assert_eq!(b.ok(json!({"do": "view"}))["view"]["space"], 2);
        b.ok(json!({"do": "space_add", "name": "Тайна", "icon": "mask", "hue": 300, "private": true}));
        assert!(b.titles("essentials").is_empty());
    }

    #[test]
    fn private_leaves_no_trace() {
        let mut b = Bench::new();
        b.open("open");
        b.ok(json!({"do": "space_add", "name": "Тайна", "icon": "mask", "hue": 300, "private": true}));
        let id = b.open("secret");
        assert!(
            b.ok(json!({"do": "suggest", "text": "secret"}))
                .to_string()
                .contains("secret.example")
        );
        assert!(
            !b.ok(json!({"do": "export"}))["data"]
                .to_string()
                .contains("secret")
        );
        assert_eq!(
            b.raw(json!({"do": "move", "tab": id, "space": 1}))["ok"],
            false
        );
        assert_eq!(
            b.raw(json!({"do": "keep", "tab": id, "kind": "essential"}))["ok"],
            false
        );
        b.ok(json!({"do": "space_go", "space": 1}));
        assert!(
            !b.ok(json!({"do": "suggest", "text": "secret"}))["data"]
                .to_string()
                .contains("secret.example")
        );
        b.ok(json!({"do": "close", "tab": id}));
        assert!(
            !b.ok(json!({"do": "export"}))["data"]
                .to_string()
                .contains("secret")
        );
        assert!(
            !b.ok(json!({"do": "history", "text": ""}))["data"]
                .to_string()
                .contains("secret")
        );
    }

    #[test]
    fn move_reorders_and_changes_space() {
        let mut b = Bench::new();
        b.open("a");
        b.open("b");
        let c = b.open("c");
        b.ok(json!({"do": "move", "tab": c, "space": 1, "index": 0}));
        assert_eq!(b.titles("tabs"), ["c", "a", "b"]);
        b.ok(json!({"do": "move", "tab": c, "space": 2}));
        assert_eq!(b.titles("tabs"), ["a", "b"]);
        assert_eq!(b.active(), Value::Null);
    }

    #[test]
    fn step_stops_at_the_ends() {
        let mut b = Bench::new();
        b.open("a");
        b.open("b");
        assert_eq!(b.raw(json!({"do": "step", "by": 1}))["ok"], false);
        b.ok(json!({"do": "step", "by": -1}));
        assert_eq!(b.active(), "a");
        assert_eq!(b.raw(json!({"do": "step", "by": -1}))["ok"], false);
    }

    #[test]
    fn tidy_spares_active_pinned_and_fresh() {
        let mut b = Bench::new();
        b.open("old");
        let pin = b.open("pin");
        b.ok(json!({"do": "keep", "tab": pin, "kind": "pinned"}));
        b.1 += 13 * HOUR;
        b.open("fresh");
        b.open("active");
        assert_eq!(
            b.ok(json!({"do": "tidy", "hours": 12}))["data"]["tidied"],
            1
        );
        assert_eq!(b.titles("tabs"), ["fresh", "active"]);
        assert_eq!(b.titles("pinned"), ["pin"]);
    }

    #[test]
    fn removing_a_space_keeps_the_last_one() {
        let mut b = Bench::new();
        let id = b.open("a");
        b.ok(json!({"do": "keep", "tab": id, "kind": "essential"}));
        b.ok(json!({"do": "space_remove", "space": 1}));
        assert_eq!(b.titles("essentials"), ["a"]);
        b.ok(json!({"do": "space_remove", "space": 2}));
        assert_eq!(
            b.raw(json!({"do": "space_remove", "space": 3}))["ok"],
            false
        );
    }

    #[test]
    fn save_and_load() {
        let mut b = Bench::new();
        b.open("a");
        b.open("b");
        let data = b.ok(json!({"do": "export"}))["data"].clone();
        let mut fresh = Bench::new();
        fresh.ok(json!({"do": "import", "data": data}));
        assert_eq!(fresh.titles("tabs"), ["a", "b"]);
        assert_eq!(fresh.active(), "b");
        assert_eq!(
            fresh.raw(json!({"do": "import", "data": {"spaces": []}}))["ok"],
            false
        );
        assert_eq!(fresh.titles("tabs"), ["a", "b"]);
    }

    #[test]
    fn shield_respects_trust() {
        let mut b = Bench::new();
        b.ok(json!({"do": "filters", "text": "||ads.net^\n##.ad"}));
        let check = json!({"do": "check", "page": "https://a.example/", "requests": [{"url": "https://ads.net/x.js", "kind": "script"}]});
        let reply = b.ok(check.clone());
        assert_eq!(reply["data"], json!({"blocked": [true], "hidden": [".ad"]}));
        b.ok(json!({"do": "trust", "host": "a.example", "on": true}));
        assert_eq!(
            b.ok(check.clone())["data"],
            json!({"blocked": [false], "hidden": []})
        );
        b.ok(json!({"do": "trust", "host": "a.example", "on": false}));
        b.ok(json!({"do": "shield", "on": false}));
        assert_eq!(b.ok(check)["data"]["blocked"][0], false);
        assert_eq!(
            b.ok(json!({"do": "rules", "limit": 100}))["data"],
            json!([])
        );
    }

    #[test]
    fn broken_requests_are_errors_not_crashes() {
        let mut b = Browser::new();
        for request in [
            "",
            "{}",
            "[]",
            r#"{"now":1,"do":"nope"}"#,
            r#"{"now":-1,"do":"view"}"#,
        ] {
            assert!(
                b.call(request.as_bytes()).contains("\"ok\":false"),
                "{request}"
            );
        }
    }

    /// Случайные команды: связи между вкладками и пространствами не должны ломаться.
    /// Шесть частей по десять прогонов: cargo гоняет их параллельно.
    fn random_commands(seeds: std::ops::RangeInclusive<u64>) {
        for seed in seeds {
            let mut b = Bench::new();
            let mut x = seed.wrapping_mul(0x9E37_79B9_7F4A_7C15);
            let mut roll = |n: u64| {
                x ^= x << 13;
                x ^= x >> 7;
                x ^= x << 17;
                x % n
            };
            for _ in 0..300 {
                let tabs = b.0.state.tabs.len() as u64;
                let tab = if tabs > 0 {
                    b.0.state.tabs[roll(tabs) as usize].id
                } else {
                    0
                };
                let spaces = b.0.state.spaces.len() as u64;
                let space = b.0.state.spaces[roll(spaces) as usize].id;
                let kind = ["essential", "pinned", "normal"][roll(3) as usize];
                let request = match roll(16) {
                    0..=3 => {
                        json!({"do": "open", "url": format!("https://s{}.example/", roll(9)), "background": roll(2) == 0})
                    }
                    4 => json!({"do": "go", "input": "x.example", "tab": tab}),
                    5 | 6 => json!({"do": "close", "tab": tab}),
                    7 => json!({"do": "reopen"}),
                    8 => json!({"do": "activate", "tab": tab}),
                    9 => json!({"do": "keep", "tab": tab, "kind": kind}),
                    10 => json!({"do": "move", "tab": tab, "space": space, "index": roll(4)}),
                    11 => json!({"do": "space_go", "space": space}),
                    12 => {
                        json!({"do": "space_add", "name": "x", "icon": "i", "hue": 1, "private": roll(2) == 0})
                    }
                    13 => json!({"do": "space_remove", "space": space}),
                    14 => json!({"do": "step", "by": 1}),
                    _ => json!({"do": "tidy", "hours": 0}),
                };
                let reply = b.raw(request.clone());
                let state = &b.0.state;
                assert!(
                    state.spaces.iter().any(|s| s.id == state.space),
                    "{request}"
                );
                for s in &state.spaces {
                    if let Some(id) = s.active {
                        assert!(
                            b.0.order(s.id).contains(&id),
                            "seed {seed}: {request} → {reply}"
                        );
                    }
                }
                for t in &state.tabs {
                    assert!(state.spaces.iter().any(|s| s.id == t.space), "{request}");
                    assert!(t.at < t.steps.len());
                    assert_eq!(t.home.is_some(), t.kind != Kind::Normal);
                    assert!(
                        !(t.kind == Kind::Essential && b.0.is_private(t.space)),
                        "{request}"
                    );
                }
                let ids: BTreeSet<u32> = state.tabs.iter().map(|t| t.id).collect();
                assert_eq!(ids.len(), state.tabs.len());
            }
            let data = b.ok(json!({"do": "export"}))["data"].clone();
            Bench::new().ok(json!({"do": "import", "data": data}));
        }
    }

    #[test]
    fn random_commands_1() {
        random_commands(1..=10);
    }

    #[test]
    fn random_commands_2() {
        random_commands(11..=20);
    }

    #[test]
    fn random_commands_3() {
        random_commands(21..=30);
    }

    #[test]
    fn random_commands_4() {
        random_commands(31..=40);
    }

    #[test]
    fn random_commands_5() {
        random_commands(41..=50);
    }

    #[test]
    fn random_commands_6() {
        random_commands(51..=60);
    }
}
