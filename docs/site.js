"use strict";

const root = document.documentElement;
const one = selector => document.querySelector(selector);
const all = selector => [...document.querySelectorAll(selector)];
const views = all("#views button");
const dialog = one("dialog");
const themeButton = one("#theme");
const systemTheme = matchMedia("(prefers-color-scheme: dark)");
const translated = all("[data-en]");
translated.forEach(element => { element.dataset.ru = element.textContent; });

function read(key) {
  try { return localStorage.getItem("libenoc." + key); }
  catch { return null; }
}
function save(key, value) {
  try { localStorage.setItem("libenoc." + key, value); }
  catch { /* Local files may lack persistent storage. */ }
}

let language = read("language");
if (!["ru", "en"].includes(language)) language = navigator.language.startsWith("ru") ? "ru" : "en";
let theme = read("theme");
if (!["dark", "light"].includes(theme)) theme = null;
let current = 0;
const t = (ru, en) => language === "ru" ? ru : en;

function renderTheme() {
  const dark = theme ? theme === "dark" : systemTheme.matches;
  root.dataset.theme = dark ? "dark" : "light";
  const label = dark ? t("Светлая тема", "Light mode") : t("Тёмная тема", "Dark mode");
  themeButton.title = label;
  themeButton.setAttribute("aria-label", label);
  one("#theme span").textContent = label;
  one("#macZoom img").src = screenshot("mac");
  one("#macZoom img").alt = t("Приём и передача данных на Mac · тестовые данные", "Mac receive and transmit rates · test data");
  updateWindowsImage();
}
themeButton.onclick = () => {
  theme = root.dataset.theme === "dark" ? "light" : "dark";
  save("theme", theme);
  renderTheme();
};
systemTheme.addEventListener("change", renderTheme);

const descriptions = [
  ["Проследи путь от компьютера через шлюз к выбранным адресам.", "Follow paths from the PC through the gateway to selected destinations."],
  ["Выбери узел на карте, чтобы посмотреть историю наблюдений.", "Select a node on the map to inspect its history."],
  ["Оставь на карте один маршрут, чтобы рассмотреть отдельные переходы.", "Isolate one route to inspect the individual hops."],
  ["Сравни предупреждения о резких изменениях с отметками лагов.", "Compare alerts about sudden changes with the moments you marked."],
  ["Восстанови последовательность событий по записям Blackbox.", "Reconstruct the sequence of events in the Blackbox timeline."]
];

function show(index) {
  current = (index + views.length) % views.length;
  const view = views[current];
  views.forEach(button => button.setAttribute("aria-pressed", String(button === view)));
  updateWindowsImage();
  one("#counter").textContent = "0" + (current + 1) + " / 0" + views.length;
  one("#description").textContent = t(...descriptions[current]);
}

function screenshot(name) {
  return "shots/" + language + "-" + root.dataset.theme + "/" + name + ".png";
}

function updateWindowsImage() {
  const view = views[current];
  const image = one("#zoom img");
  image.src = screenshot(view.value);
  image.alt = view.textContent + t(" — тестовые данные", " — test data");
  if (dialog.open) updateDialog();
}

function updateDialog() {
  const mac = dialog.dataset.platform === "mac";
  const source = one(mac ? "#macZoom img" : "#zoom img");
  const target = one("dialog img");
  target.src = source.getAttribute("src");
  target.alt = source.alt;
  target.width = source.getAttribute("width");
  target.height = source.getAttribute("height");
  one("#shotTitle").textContent = mac ? one("#macTitle").textContent : views[current].textContent;
  one(".scroll").scrollTo(0, 0);
}

function enlarge(platform) {
  dialog.dataset.platform = platform;
  updateDialog();
  dialog.showModal();
}

function translate() {
  root.lang = language;
  document.title = "LIBE NOC · " + t("Мониторинг сети на Windows и macOS", "Network monitoring for Windows and macOS");
  translated.forEach(element => { element.textContent = t(element.dataset.ru, element.dataset.en); });
  all("#languages button").forEach(button => button.setAttribute("aria-pressed", String(button.value === language)));
  all(".prev").forEach(button => button.setAttribute("aria-label", t("Предыдущий снимок", "Previous screenshot")));
  all(".next").forEach(button => button.setAttribute("aria-label", t("Следующий снимок", "Next screenshot")));
  renderTheme();
  show(current);
}

all("#languages button").forEach(button => {
  button.onclick = () => {
    language = button.value;
    save("language", language);
    translate();
  };
});
views.forEach((button, index) => {
  button.onclick = () => show(index);
  button.onkeydown = event => {
    if (!["ArrowLeft", "ArrowRight"].includes(event.key)) return;
    event.preventDefault();
    show(index + (event.key === "ArrowRight" ? 1 : -1));
    views[current].focus();
  };
});
all(".prev").forEach(button => { button.onclick = () => show(current - 1); });
all(".next").forEach(button => { button.onclick = () => show(current + 1); });
one("#zoom").onclick = () => enlarge("windows");
one("#macZoom").onclick = () => enlarge("mac");
one("#close").onclick = () => dialog.close();
dialog.onclick = event => {
  if (event.target === dialog) dialog.close();
};
translate();
