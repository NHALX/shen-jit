// The Performance history page's view of each machine's runs. tools/perf_history.py puts the
// runs in the page as JSON, beside static charts, and puts this script after them. It replaces
// the charts with a comparison of two releases, for a measure the reader chooses, and every run
// of one workload across the releases.
(function () {
  'use strict';
  var NS = 'http://www.w3.org/2000/svg';
  var MINUS = '−';

  function node(tag, attrs, text) {
    var e = document.createElement(tag);
    for (var k in attrs) e.setAttribute(k, attrs[k]);
    if (text !== undefined) e.textContent = text;
    return e;
  }

  function shape(tag, attrs, title) {
    var e = document.createElementNS(NS, tag);
    for (var k in attrs) e.setAttribute(k, attrs[k]);
    if (title) e.appendChild(shape('title', {})).textContent = title;
    return e;
  }

  function median(xs) {
    var s = xs.slice().sort(function (a, b) { return a - b; }), n = s.length;
    return n % 2 ? s[(n - 1) / 2] : (s[n / 2 - 1] + s[n / 2]) / 2;
  }

  function amount(x, unit) {
    var a = Math.abs(x);
    var s = unit === '' || a >= 100 ? Math.round(x).toLocaleString('en-US')
      : a >= 10 ? x.toFixed(1) : x.toFixed(2);
    return unit ? s + ' ' + unit : s;
  }

  function change(f) {
    var p = (Math.abs(f) * 100).toFixed(1);
    return p === '0.0' ? 'no change' : (f < 0 ? MINUS : '+') + p + '%';
  }

  function select(label, options, value, onchange) {
    var wrap = node('label', {}, label + ' ');
    var s = node('select', {});
    options.forEach(function (o) { s.appendChild(node('option', { value: o[0] }, o[1])); });
    s.value = value;
    s.addEventListener('change', function () { onchange(s.value); });
    wrap.appendChild(s);
    return wrap;
  }

  function setup(app) {
    var data = JSON.parse(app.querySelector('.perf-data').textContent);
    var V = data.versions, newest = V[V.length - 1];
    var state = { measure: data.measures[0][0], from: V[0], to: newest, workload: data.workloads[0].name };
    var units = {}, labels = {};
    data.measures.forEach(function (m) { labels[m[0]] = m[1]; units[m[0]] = m[2]; });
    var versions = V.map(function (v) { return [v, v]; });

    var controls = node('div', { class: 'perf-controls' });
    controls.appendChild(select('Measure', data.measures, state.measure, function (v) { state.measure = v; draw(); }));
    var pick = {
      from: controls.appendChild(select('From', versions, state.from, function (v) { state.from = v; draw(); }))
        .querySelector('select'),
      to: controls.appendChild(select('To', versions, state.to, function (v) { state.to = v; draw(); }))
        .querySelector('select')
    };
    var caption = node('p', { class: 'perf-caption' });
    var rows = node('div', { class: 'perf-rows', role: 'list' });
    var legend = node('p', { class: 'perf-legend' });
    legend.innerHTML = '<span class="perf-key-dot"></span> median <span class="perf-key-range"></span> ' +
      'every run of the second release <span class="perf-key-noise"></span> the run’s noise';
    var heading = node('p', { class: 'perf-caption perf-detail-title' });
    var detail = shape('svg', { class: 'perf-detail', viewBox: '0 0 720 240', width: '100%', role: 'img' });
    [controls, caption, rows, legend, heading, detail].forEach(function (e) { app.appendChild(e); });
    app.querySelector('.perf-static').hidden = true;

    function runs(w, v) {
      var by = w.runs[state.measure];
      return by && by[v] ? by[v] : null;
    }

    function draw() {
      var unit = units[state.measure], label = labels[state.measure];
      // A count that newer releases added: offer only the releases that report it, and compare
      // the nearest of them, keeping the reader's choice for the measures that have it.
      var reported = V.filter(function (v) {
        return data.workloads.some(function (w) { return runs(w, v); });
      });
      var shown = {};
      ['from', 'to'].forEach(function (end) {
        Array.prototype.forEach.call(pick[end].options, function (o) { o.disabled = reported.indexOf(o.value) < 0; });
        shown[end] = reported.indexOf(state[end]) >= 0 ? state[end]
          : end === 'from' ? reported[0] : reported[reported.length - 1];
        pick[end].value = shown[end];
      });
      var single = reported.length === 1;
      var a = shown.from, b = shown.to;
      var list = data.workloads.map(function (w) {
        var A = runs(w, a), B = runs(w, b), noise = w.noise[state.measure] || 0;
        if (!A || !B) return { w: w, missing: true };
        var base = median(A);
        // A count of zero has no ratio: compare it as equal or as from nothing.
        if (base === 0) return { w: w, zero: true, value: median(B), c: 0, lo: 0, hi: 0, noise: 0 };
        var ratios = B.map(function (x) { return x / base - 1; });
        return { w: w, c: median(B) / base - 1, lo: Math.min.apply(null, ratios), hi: Math.max.apply(null, ratios),
                 noise: noise, value: median(B) };
      });
      // The scale fits the medians and the noise, and the runs within twice as far. A run beyond
      // that, as a stall of the machine can give, stops at the edge with an arrow, so that it does
      // not squash every other workload; the row's title gives it.
      var fit = 0.02;
      list.forEach(function (r) {
        if (!r.missing && !r.zero) fit = Math.max(fit, Math.abs(r.c), r.noise);
      });
      var ext = fit;
      list.forEach(function (r) {
        if (!r.missing && !r.zero) [-r.lo, r.hi].forEach(function (f) { if (f <= 2 * fit) ext = Math.max(ext, f); });
      });
      var clipped = list.some(function (r) { return !r.missing && !r.zero && Math.max(-r.lo, r.hi) > ext; });
      ext *= 1.15;
      function x(f) { return (Math.max(-ext, Math.min(ext, f)) + ext) / (2 * ext) * 100; }
      caption.textContent = single
        ? 'Only ' + b + ' reports ' + label.toLowerCase() + ', so there is nothing to compare: each workload\u2019s value in it.'
        : label + ' in ' + b + ' against ' + a + ', by workload: left of the dashed line is lower. ' +
          'The scale runs from ' + change(-ext) + ' to ' + change(ext) + '.' +
          (clipped ? ' A run beyond it stops at its edge, with an arrow.' : '');
      rows.textContent = '';
      list.forEach(function (r) {
        var row = node('div', { class: 'perf-row' + (r.w.name === state.workload ? ' perf-selected' : ''),
                                role: 'listitem', tabindex: '0' });
        row.appendChild(node('span', { class: 'perf-name' }, r.w.name));
        var track = node('span', { class: 'perf-track' });
        var bar = shape('svg', { viewBox: '0 0 100 16', preserveAspectRatio: 'none' });
        if (!r.missing && !r.zero && !single) {
          if (r.noise) bar.appendChild(shape('rect', { x: x(-r.noise), width: x(r.noise) - x(-r.noise), y: 0, height: 16,
                                                       class: 'perf-noise' }));
          bar.appendChild(shape('line', { x1: x(r.lo), x2: x(r.hi), y1: 8, y2: 8, class: 'perf-range' }));
          if (r.lo < -ext) bar.appendChild(shape('polygon', { points: '0,8 2.5,2 2.5,14', class: 'perf-beyond' }));
          if (r.hi > ext) bar.appendChild(shape('polygon', { points: '100,8 97.5,2 97.5,14', class: 'perf-beyond' }));
        }
        if (!single) bar.appendChild(shape('line', { x1: 50, x2: 50, y1: 0, y2: 16, class: 'perf-zero' }));
        track.appendChild(bar);
        var text;
        if (r.missing) {
          text = 'not in ' + (runs(r.w, a) ? b : a);
          row.title = r.w.name + ': not measured in ' + (runs(r.w, a) ? b : a);
        } else if (r.zero) {
          text = r.value === 0 ? 'none in both' : 'none in ' + a;
          row.title = r.w.name + ': ' + amount(r.value, unit) + ' in ' + b + ', none in ' + a;
        } else if (single) {
          text = amount(r.value, unit);
          row.title = r.w.name + ': ' + text + ' in ' + b;
        } else {
          var dot = node('span', { class: 'perf-dot' });
          dot.style.left = x(r.c) + '%';
          track.appendChild(dot);
          text = Math.abs(r.c) < r.noise ? 'within noise' : change(r.c);
          row.title = r.w.name + ': ' + amount(r.value, unit) + ' in ' + b + ', ' + change(r.c) + ' from ' + a +
            '; runs ' + change(r.lo) + ' to ' + change(r.hi) + (r.noise ? '; noise ±' + (r.noise * 100).toFixed(1) + '%' : '');
        }
        row.appendChild(track);
        var quiet = r.missing || r.zero || (!single && Math.abs(r.c) < r.noise);
        row.appendChild(node('span', { class: 'perf-value' + (quiet ? ' perf-quiet' : '') }, text));
        function choose() { state.workload = r.w.name; draw(); }
        row.addEventListener('click', choose);
        row.addEventListener('keydown', function (e) {
          if (e.key === 'Enter' || e.key === ' ') { e.preventDefault(); choose(); }
        });
        rows.appendChild(row);
      });
      drawDetail();
    }

    function drawDetail() {
      var unit = units[state.measure], label = labels[state.measure];
      var w = data.workloads.filter(function (w) { return w.name === state.workload; })[0];
      var known = V.filter(function (v) { return runs(w, v); });
      while (detail.firstChild) detail.removeChild(detail.firstChild);
      if (!known.length) {
        heading.textContent = w.name + ': not available';
        return;
      }
      var last = known[known.length - 1];
      heading.textContent = w.name + ', ' + label.toLowerCase() + ': ' + amount(median(runs(w, last)), unit) + ' in ' + last +
        '. Every run of each release, with a line through the medians.';
      detail.setAttribute('aria-label', label + ' of ' + w.name + ' in every run of each release');
      // The scale fits the medians and runs near them: as far again as the medians spread, or a
      // tenth of the largest. A run beyond that, as a stall of the machine can give, is an arrow
      // at the edge, and the release's title gives it.
      var meds = known.map(function (v) { return median(runs(w, v)); });
      var mlo = Math.min.apply(null, meds), mhi = Math.max.apply(null, meds);
      var reach = Math.max(mhi - mlo, Math.abs(mhi) * 0.1);
      var near = [];
      known.forEach(function (v) {
        near = near.concat(runs(w, v).filter(function (s) { return s >= mlo - reach && s <= mhi + reach; }));
      });
      var lo = Math.min.apply(null, near.concat(meds)), hi = Math.max.apply(null, near.concat(meds));
      var pad = (hi - lo) * 0.15 || Math.abs(hi) * 0.05 || 1;
      lo -= pad; hi += pad;
      var left = 76, right = 704, top = 12, bottom = 204;
      function y(v) { return bottom - (v - lo) / (hi - lo) * (bottom - top); }
      function xv(i) { return V.length > 1 ? left + 16 + i * (right - left - 32) / (V.length - 1) : (left + right) / 2; }
      for (var k = 0; k <= 3; k++) {
        var t = lo + k * (hi - lo) / 3;
        detail.appendChild(shape('line', { x1: left, x2: right, y1: y(t), y2: y(t), class: 'perf-grid' }));
        detail.appendChild(shape('text', { x: left - 8, y: y(t) + 4, 'text-anchor': 'end', class: 'perf-tick' }))
          .textContent = amount(t, unit);
      }
      var points = [];
      var step = Math.max(1, Math.ceil(V.length / 10));
      V.forEach(function (v, i) {
        if (i % step === 0 || i === V.length - 1) {
          detail.appendChild(shape('text', { x: xv(i), y: 228, 'text-anchor': 'middle', class: 'perf-tick' })).textContent = v;
        }
        var r = runs(w, v);
        if (!r) return;
        var spread = Math.min(12, (right - left) / V.length / 4);
        r.forEach(function (s, j) {
          var cx = xv(i) + (r.length > 1 ? -spread + 2 * spread * j / (r.length - 1) : 0);
          if (s > hi) {
            detail.appendChild(shape('polygon', { points: [cx, top, cx - 4, top + 7, cx + 4, top + 7].join(' '), class: 'perf-beyond' }));
          } else if (s < lo) {
            detail.appendChild(shape('polygon', { points: [cx, bottom, cx - 4, bottom - 7, cx + 4, bottom - 7].join(' '), class: 'perf-beyond' }));
          } else {
            detail.appendChild(shape('circle', { cx: cx, cy: y(s), r: 2.5, class: 'perf-sample' }));
          }
        });
        points.push(xv(i) + ',' + y(median(r)));
      });
      detail.appendChild(shape('polyline', { points: points.join(' '), class: 'perf-line' }));
      V.forEach(function (v, i) {
        var r = runs(w, v);
        if (!r) return;
        var m = median(r);
        var tip = v + ': median ' + amount(m, unit) + (r.length > 1 ? ', ' + r.length + ' runs from ' +
          amount(Math.min.apply(null, r), unit) + ' to ' + amount(Math.max.apply(null, r), unit) : '') +
          (v === last || median(runs(w, last)) === 0 ? '' : ', ' + change(m / median(runs(w, last)) - 1) + ' from ' + last);
        var g = detail.appendChild(shape('g', {}, tip));
        g.appendChild(shape('circle', { cx: xv(i), cy: y(m), r: 5, class: 'perf-median' }));
        g.appendChild(shape('circle', { cx: xv(i), cy: y(m), r: 14, class: 'perf-hit' }));
      });
    }

    draw();
  }

  Array.prototype.forEach.call(document.querySelectorAll('.perf-app'), setup);
})();
