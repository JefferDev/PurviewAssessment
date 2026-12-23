/* ═══════════════════════════════════════════════════════════════════════════
   PurviewAssessment — report.js
   Interactividad compartida de todos los informes. Sin dependencias externas.
   El bootstrap anti-parpadeo del tema se inyecta aparte en <head>
   (ver New-PavHtmlDocument).
   ═══════════════════════════════════════════════════════════════════════════ */

/* Conmutador de tema día/noche con persistencia local */
function pavToggleTheme() {
  var root = document.documentElement;
  var next = (root.getAttribute('data-theme') === 'light') ? 'dark' : 'light';
  root.setAttribute('data-theme', next);
  try { localStorage.setItem('pav-report-theme', next); } catch (e) {}
}

/* Colapsar/expandir una tarjeta */
function pavToggleCard(head) {
  head.parentElement.classList.toggle('exp');
}

/* Expandir/contraer todas las tarjetas del panel visible, con sus reglas */
function pavToggleAll() {
  var scope = document.querySelector('.pav-panel.active') || document;
  var cards = scope.querySelectorAll('.pav-card');
  var rules = scope.querySelectorAll('details.pav-rule');
  var expand = false, i;
  for (i = 0; i < cards.length; i++) { if (!cards[i].classList.contains('exp')) { expand = true; break; } }
  for (i = 0; i < rules.length && !expand; i++) { if (!rules[i].open) { expand = true; } }
  for (i = 0; i < cards.length; i++) { cards[i].classList.toggle('exp', expand); }
  for (i = 0; i < rules.length; i++) { rules[i].open = expand; }
}

/* Cambiar de pestaña (informe consolidado) */
function pavSwitchTab(btn, panelId) {
  document.querySelectorAll('.pav-tab').forEach(function (t) { t.classList.remove('active'); });
  document.querySelectorAll('.pav-panel').forEach(function (p) { p.classList.remove('active'); });
  btn.classList.add('active');
  var panel = document.getElementById(panelId);
  if (panel) { panel.classList.add('active'); }
  pavFilter(); /* re-aplica el filtro activo al nuevo panel */
}

/* Búsqueda y botones se combinan. Cada panel conserva sus propios botones, de
   modo que al cambiar de pestaña lo marcado coincide con lo que se muestra. */
function pavFilterBy(btn, attr, value) {
  var was = btn.classList.contains('active');
  var b = btn.parentNode.getElementsByClassName('pav-chip');
  for (var i = 0; i < b.length; i++) { b[i].classList.remove('active'); b[i].setAttribute('aria-pressed', 'false'); }
  if (!was) {
    btn.classList.add('active');
    btn.setAttribute('aria-pressed', 'true');
    btn.setAttribute('data-attr', attr);
    btn.setAttribute('data-value', value);
  }
  pavFilter();
}
function pavFilter() {
  var scope = document.querySelector('.pav-panel.active') || document;
  var q = ((document.getElementById('pav-search') || {}).value || '').toLowerCase();
  var chips = scope.querySelectorAll('.pav-chip.active');
  scope.querySelectorAll('.pav-card').forEach(function (c) {
    var ok = true;
    for (var i = 0; i < chips.length; i++) {
      if (c.getAttribute('data-' + chips[i].getAttribute('data-attr')) !== chips[i].getAttribute('data-value')) { ok = false; break; }
    }
    if (ok && q) { ok = ((c.getAttribute('data-name') || '') + ' ' + c.textContent).toLowerCase().indexOf(q) > -1; }
    c.style.display = ok ? '' : 'none';
  });
}
