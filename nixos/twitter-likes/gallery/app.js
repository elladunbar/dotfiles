"use strict";
const $ = (id) => document.getElementById(id);
const fields = ["q", "kind", "year", "sort"];
let items = [], next = null, columns = [], run = 0, busy = false, current = -1;

const el = (tag, props = {}, ...kids) => { const e = Object.assign(document.createElement(tag), props); e.append(...kids); return e; };
const when = (d) => d ? new Date(d).toLocaleDateString(undefined, { year: "numeric", month: "short", day: "numeric" }) : "Date unknown";
const label = (p) => [when(p.date), p.video && "video on X", p.gone && "no longer on X"].filter(Boolean).join(" · ");

function card(p, i) {
  const c = el("button", { type: "button", className: p.photos.length ? "card pic" : "card" });
  if (p.photos.length) {
    const f = p.photos[0], img = el("img", { loading: "lazy", decoding: "async", alt: f.alt });
    img.style.aspectRatio = f.w && f.h ? Math.max(f.w / f.h, 0.5) : 1;
    img.src = "/thumb/" + f.key; c.append(img);
    if (p.photos.length > 1) c.append(el("span", { className: "n", textContent: p.photos.length + " photos" }));
  }
  if (p.text) c.append(el("p", { textContent: p.text }));
  else if (!p.photos.length) c.append(el("p", { textContent: "No text saved" }));
  c.append(el("small", { textContent: label(p) }));
  c.addEventListener("click", () => open(i));
  return c;
}

const wanted = () => Math.max(1, Math.min(8, Math.round((innerWidth - 20) / 300)));
function place(from) {
  for (let i = from; i < items.length; i++)
    columns.reduce((a, b) => b.offsetHeight < a.offsetHeight ? b : a).append(card(items[i], i));
}
function layout() {
  columns = Array.from({ length: wanted() }, () => el("div", { className: "col" }));
  $("grid").replaceChildren(...columns); place(0);
}

async function load(reset) {
  if (busy && !reset) return;
  if (!reset && next === null) return;
  const mine = reset ? ++run : run; busy = true;
  const params = new URLSearchParams(fields.map((f) => [f, $(f).value]).filter(([, v]) => v));
  if (reset) history.replaceState(null, "", params.size ? "?" + params : "/"); else params.set("offset", next);
  try {
    const r = await fetch("/api/likes?" + params); if (!r.ok) throw new Error();
    const d = await r.json(); if (mine !== run) return;
    if ($("year").options.length === 1) {
      $("year").append(...d.years.map((y) => new Option(y, y)));
      $("year").value = new URLSearchParams(location.search).get("year") || startYear;
    }
    const from = reset ? 0 : items.length;
    items = reset ? d.items : items.concat(d.items); next = d.next;
    if (reset) { scrollTo(0, 0); layout(); } else place(from);
    $("count").textContent = d.total.toLocaleString() + (d.total === 1 ? " like" : " likes");
    $("note").textContent = d.total ? "" : "No likes match. Try fewer words or another year.";
  } catch { if (mine === run) $("note").textContent = "Couldn't load likes. Check that the gallery is running, then reload."; return; }
  finally { if (mine === run) busy = false; }
  if (near()) load(false);
}
const near = () => next !== null && $("more").getBoundingClientRect().top < innerHeight + 1200;

function open(i) { if (items[i]) { current = i; show(items[i]); } }
function show(p) { // current is -1 when opened from a link, outside the list
  $("photos").replaceChildren(...p.photos.map((f) => {
    const img = el("img", { src: "/photo/" + f.key, alt: f.alt, title: f.alt });
    if (f.w && f.h) { img.width = f.w; img.height = f.h; }
    img.addEventListener("click", () => img.classList.toggle("zoom")); return img;
  }));
  $("photos").scrollTop = 0;
  $("text").replaceChildren(...p.text.split(/(https?:\/\/\S+)/).map((s, n) =>
    n % 2 ? el("a", { href: s, textContent: s, target: "_blank", rel: "noreferrer" }) : s));
  $("meta").replaceChildren(label(p), " · ",
    el("a", { href: "https://x.com/i/web/status/" + p.id, textContent: "Open on X", target: "_blank", rel: "noreferrer" }));
  $("prev").disabled = current <= 0; $("next").disabled = current < 0 || (current === items.length - 1 && next === null);
  history.replaceState(null, "", location.pathname + location.search + "#" + p.id); // a link to this like
  if (!$("view").open) $("view").showModal();
}
async function step(by) {
  if (current < 0 || current + by < 0) return;
  if (current + by >= items.length) await load(false);
  open(current + by);
}

const start = new URLSearchParams(location.search), startYear = start.get("year") || "";
if (/^\d{4}$/.test(startYear)) $("year").append(new Option(startYear, startYear));
for (const f of fields) if (start.get(f)) $(f).value = start.get(f);
if (startYear) { // keep the filter for the first request, then swap in the full list
  fetch("/api/likes").then((r) => r.json()).then((d) => {
    $("year").replaceChildren(new Option("Any year", ""), ...d.years.map((y) => new Option(y, y))); $("year").value = startYear; });
}
let timer; $("q").addEventListener("input", () => { clearTimeout(timer); timer = setTimeout(() => load(true), 180); });
for (const f of ["kind", "year", "sort"]) $(f).addEventListener("change", () => load(true));
addEventListener("scroll", () => { if (near()) load(false); }, { passive: true });
addEventListener("resize", () => { if (columns.length !== wanted()) layout(); });
$("prev").addEventListener("click", () => step(-1)); $("next").addEventListener("click", () => step(1));
$("view").addEventListener("close", () => history.replaceState(null, "", location.pathname + location.search));
$("close").addEventListener("click", () => $("view").close());
$("view").addEventListener("click", (e) => { if (e.target === $("view")) $("view").close(); });
addEventListener("keydown", (e) => {
  if ($("view").open) { if (e.key === "ArrowLeft") step(-1); if (e.key === "ArrowRight") step(1); }
  else if (e.key === "/" && document.activeElement !== $("q")) { e.preventDefault(); $("q").focus(); }
});
async function openLinked(id) {
  if (!/^\d+$/.test(id)) return;
  const r = await fetch("/api/likes/" + id).catch(() => null);
  if (r?.ok) { current = -1; show(await r.json()); }
}
addEventListener("hashchange", () => openLinked(location.hash.slice(1)));
const linked = location.hash.slice(1);
load(true).then(() => openLinked(linked));
