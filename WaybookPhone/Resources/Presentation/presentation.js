/* Waybook holiday presentation. Reads window.WAYBOOK (data.js) and builds the story; the
   slideshow plays the same entries with the route animated from stop to stop. A classic
   script on purpose: module scripts don't load from file:// pages. */
(function () {
  'use strict';

  var D = window.WAYBOOK;
  if (!D) {
    document.body.textContent = 'data.js is missing next to index.html.';
    return;
  }
  D.days = D.days || [];

  function L(key, fallback) {
    return (D.labels && D.labels[key]) || fallback;
  }

  document.documentElement.lang = D.lang || 'en';
  document.title = D.title || 'Waybook';

  function el(tag, cls, parent, text) {
    var e = document.createElement(tag);
    if (cls) e.className = cls;
    if (text != null) e.textContent = text;
    if (parent) parent.appendChild(e);
    return e;
  }

  var SVG = 'http://www.w3.org/2000/svg';

  function dayLabel(i) {
    return L('day', 'Day %d').replace('%d', String(i + 1));
  }

  // ---------------------------------------------------------------- maps

  function cumulative(route) {
    var c = [0];
    for (var i = 1; i < route.length; i++) {
      var dx = route[i][0] - route[i - 1][0];
      var dy = route[i][1] - route[i - 1][1];
      c.push(c[i - 1] + Math.sqrt(dx * dx + dy * dy));
    }
    return c;
  }

  /** The route up to `len` (in image pixels) as polyline points, and the point reached. */
  function partial(route, cum, len) {
    if (!route.length) return { points: '', x: 0, y: 0 };
    var pts = [route[0][0] + ',' + route[0][1]];
    var x = route[0][0], y = route[0][1];
    for (var i = 1; i < route.length; i++) {
      if (cum[i] <= len) {
        x = route[i][0];
        y = route[i][1];
        pts.push(x + ',' + y);
        continue;
      }
      var seg = cum[i] - cum[i - 1];
      var f = seg > 0 ? (len - cum[i - 1]) / seg : 0;
      x = route[i - 1][0] + (route[i][0] - route[i - 1][0]) * f;
      y = route[i - 1][1] + (route[i][1] - route[i - 1][1]) * f;
      pts.push(x.toFixed(1) + ',' + y.toFixed(1));
      break;
    }
    return { points: pts.join(' '), x: x, y: y };
  }

  /** A map image with the route and the stops drawn over it. */
  function MapView(map, opts) {
    opts = opts || {};
    var root = el('div', 'map');
    root.style.setProperty('--ar', String(map.w / map.h));
    var img = el('img', null, root);
    img.alt = '';
    img.decoding = 'async';
    if (opts.lazy) img.loading = 'lazy';
    img.src = map.file;

    var svg = document.createElementNS(SVG, 'svg');
    svg.setAttribute('viewBox', '0 0 ' + map.w + ' ' + map.h);
    svg.setAttribute('preserveAspectRatio', 'none');
    var route = map.route || [];
    var all = route.map(function (p) { return p[0] + ',' + p[1]; }).join(' ');
    var ghost = document.createElementNS(SVG, 'polyline');
    ghost.setAttribute('class', 'route-ghost');
    ghost.setAttribute('points', all);
    var trail = document.createElementNS(SVG, 'polyline');
    trail.setAttribute('class', 'route');
    trail.setAttribute('points', opts.animated ? '' : all);
    if (!opts.animated) ghost.style.display = 'none';
    svg.appendChild(ghost);
    svg.appendChild(trail);
    root.appendChild(svg);

    var head = null;
    if (opts.animated && route.length) {
      head = el('div', 'head', root);
      place(head, route[0][0], route[0][1]);
    }

    var stops = (map.stops || []).map(function (s, i) {
      var node = el('div', 'stop', root);
      // Labels on the right half point left, so they stay inside the map.
      if (s.x > map.w * 0.62) node.classList.add('left');
      if (opts.numbers) el('span', 'pin', node, String(i + 1));
      else el('span', 'pin', node, '');
      if (s.name && opts.labels !== false) el('span', 'name', node, s.name);
      place(node, s.x, s.y);
      if (opts.animated) node.classList.add('pending');
      return node;
    });

    function place(node, x, y) {
      node.style.left = (x / map.w * 100) + '%';
      node.style.top = (y / map.h * 100) + '%';
    }

    var cum = cumulative(route);
    return {
      root: root,
      cum: cum,
      total: cum[cum.length - 1] || 0,
      /** Shows the route travelled up to `len` and the stops reached by then. */
      progress: function (len) {
        var p = partial(route, cum, len);
        trail.setAttribute('points', p.points);
        if (head) place(head, p.x, p.y);
        (map.stops || []).forEach(function (s, i) {
          if (cum[Math.min(s.at, cum.length - 1)] <= len + 0.5) stops[i].classList.remove('pending');
        });
      },
      highlight: function (i) {
        stops.forEach(function (n, j) { n.classList.toggle('current', j === i); });
      },
      reveal: function (i) {
        if (stops[i]) stops[i].classList.remove('pending');
      }
    };
  }

  // ---------------------------------------------------------------- story

  var media = [];   // every photo and video, for the lightbox

  function stopName(day, i) {
    if (i == null) return L('onTheWay', 'On the way');
    var s = day.map && day.map.stops[i];
    return (s && s.name) || L('stop', 'Stop') + ' ' + (i + 1);
  }

  function renderStory() {
    var main = document.getElementById('story');
    var hero = el('header', 'hero', main);
    if (D.overview && D.overview.file) hero.appendChild(MapView(D.overview, { labels: false }).root);
    var text = el('div', 'hero-text', hero);
    el('h1', null, text, D.title);
    if (D.subtitle) el('p', 'subtitle', text, D.subtitle);
    if (D.stats && D.stats.length) {
      var ul = el('ul', 'stats', text);
      D.stats.forEach(function (s) { el('li', null, ul, s); });
    }
    var play = el('button', 'play', text, '▶︎  ' + L('slideshow', 'Slideshow'));
    play.type = 'button';
    play.addEventListener('click', function () { Show.open(0); });

    if (D.overview && D.overview.file && D.overview.route && D.overview.route.length > 1) {
      var ov = el('section', 'overview', main);
      ov.appendChild(MapView(D.overview, { numbers: false, lazy: true }).root);
    }

    if (D.days.length > 1) {
      var nav = el('nav', 'days-nav', main);
      D.days.forEach(function (day, i) {
        var a = el('a', null, nav, dayLabel(i));
        a.href = '#day-' + (i + 1);
        a.title = day.title + (day.places ? ' · ' + day.places : '');
      });
    }

    D.days.forEach(function (day, di) {
      var sec = el('section', 'day', main);
      sec.id = 'day-' + (di + 1);
      var head = el('div', 'day-head', sec);
      el('p', 'kicker', head, dayLabel(di));
      el('h2', null, head, day.title);
      if (day.places) el('p', 'places', head, day.places);
      if (day.summary) el('p', 'summary', head, day.summary);
      if (day.map && day.map.file) sec.appendChild(MapView(day.map, { numbers: true, lazy: true }).root);

      var lastStop;
      var gallery = null;
      (day.entries || []).forEach(function (e, n) {
        if (n === 0 || e.stop !== lastStop) {
          var sh = el('div', 'stop-head' + (e.stop == null ? ' way' : ''), sec);
          el('span', 'pin', sh, e.stop == null ? '→' : String(e.stop + 1));
          el('span', null, sh, stopName(day, e.stop));
          var s = e.stop != null && day.map && day.map.stops[e.stop];
          if (s && s.time) el('span', 'when', sh, s.time);
          lastStop = e.stop;
          gallery = null;
        }
        if (e.kind === 'text') {
          var note = el('div', 'note', sec);
          el('span', 'time', note, e.time);
          note.appendChild(document.createTextNode(e.text));
          gallery = null;
          return;
        }
        if (!gallery) gallery = el('div', 'gallery', sec);
        var index = media.length;
        media.push({ entry: e, day: day, di: di });
        var tile = el('button', 'tile', gallery);
        tile.type = 'button';
        tile.style.setProperty('--a', String(Math.max(0.5, Math.min(2.5, (e.w || 4) / (e.h || 3)))));
        var img = el('img', null, tile);
        img.loading = 'lazy';
        img.decoding = 'async';
        img.alt = e.time;
        img.src = e.kind === 'video' ? (e.poster || '') : e.file;
        if (e.kind === 'video') el('span', 'badge', tile, '▶︎ ' + duration(e.duration));
        tile.addEventListener('click', function () { Lightbox.open(index); });
      });
    });

    var foot = el('footer', 'foot', main);
    foot.textContent = 'Waybook' + (D.createdAt ? ' · ' + D.createdAt : '');
  }

  function duration(s) {
    if (!s) return '';
    s = Math.round(s);
    return Math.floor(s / 60) + ':' + ('0' + (s % 60)).slice(-2);
  }

  // ---------------------------------------------------------------- lightbox

  var Lightbox = (function () {
    var box = document.getElementById('lightbox');
    var fig = box.querySelector('.lightbox-media');
    var cap = box.querySelector('.lightbox-caption');
    var index = 0;
    var touchX = null;

    function show(i) {
      index = (i + media.length) % media.length;
      var m = media[index];
      fig.textContent = '';
      if (m.entry.kind === 'video') {
        var v = el('video', null, fig);
        v.controls = true;
        v.autoplay = true;
        v.playsInline = true;
        v.poster = m.entry.poster || '';
        v.src = m.entry.file;
      } else {
        var img = el('img', null, fig);
        img.alt = '';
        img.src = m.entry.file;
      }
      cap.textContent = dayLabel(m.di) + ' · ' + m.day.title + ' · ' + m.entry.time + ' · ' + stopName(m.day, m.entry.stop);
      [index - 1, index + 1].forEach(function (j) {
        var n = media[(j + media.length) % media.length];
        if (n && n.entry.kind === 'photo') new Image().src = n.entry.file;
      });
    }

    function close() {
      box.hidden = true;
      fig.textContent = '';
      document.body.classList.remove('no-scroll');
    }

    box.addEventListener('click', function (ev) {
      var act = ev.target.getAttribute && ev.target.getAttribute('data-act');
      if (act === 'prev') show(index - 1);
      else if (act === 'next') show(index + 1);
      else if (act === 'close' || ev.target === box || ev.target === fig) close();
    });
    box.addEventListener('touchstart', function (ev) { touchX = ev.touches[0].clientX; }, { passive: true });
    box.addEventListener('touchend', function (ev) {
      if (touchX == null) return;
      var dx = ev.changedTouches[0].clientX - touchX;
      touchX = null;
      if (Math.abs(dx) > 50) show(index + (dx < 0 ? 1 : -1));
    });

    return {
      open: function (i) {
        if (!media.length) return;
        box.hidden = false;
        document.body.classList.add('no-scroll');
        show(i);
      },
      isOpen: function () { return !box.hidden; },
      key: function (k) {
        if (k === 'ArrowRight') show(index + 1);
        else if (k === 'ArrowLeft') show(index - 1);
        else if (k === 'Escape') close();
      }
    };
  })();

  // ---------------------------------------------------------------- slideshow

  var Show = (function () {
    var root = document.getElementById('show');
    var stage = root.querySelector('.show-stage');
    var where = root.querySelector('.show-where');
    var toggleButton = root.querySelector('[data-act="toggle"]');
    var slides = null;
    var index = 0;
    var playing = true;
    var current = null;     // { node, duration, started, video, stop() }
    var timer = null;
    var idleTimer = null;
    var wakeLock = null;
    var PHOTO = 6000;

    function build() {
      var list = [{ type: 'title' }];
      var ov = D.overview;
      if (ov && ov.file && ov.route && ov.route.length > 1) {
        list.push({ type: 'route', map: ov, from: 0, to: ov.route.length - 1, overview: true });
      }
      D.days.forEach(function (day, di) {
        list.push({ type: 'day', day: day, di: di });
        var map = day.map && day.map.file && day.map.route && day.map.route.length ? day.map : null;
        var reached = 0;
        var started = false;
        var lastStop;
        (day.entries || []).forEach(function (e, n) {
          if (map && e.stop != null && (n === 0 || e.stop !== lastStop)) {
            var target = map.stops[e.stop] ? map.stops[e.stop].at : reached;
            if (target > reached || !started) {
              list.push({ type: 'route', map: map, day: day, di: di, from: reached, to: Math.max(target, reached), stop: e.stop });
              started = true;
            }
            reached = Math.max(reached, target);
          }
          lastStop = e.stop;
          list.push({ type: e.kind, entry: e, day: day, di: di });
        });
        if (map && reached < map.route.length - 1) {
          list.push({ type: 'route', map: map, day: day, di: di, from: reached, to: map.route.length - 1, stop: null });
        }
      });
      list.push({ type: 'end' });
      return list;
    }

    function backdrop(node, url) {
      if (!url) return;
      var b = el('div', 'backdrop', node);
      b.style.backgroundImage = 'url("' + url.replace(/"/g, '%22') + '")';
    }

    function statsList(parent) {
      if (!D.stats || !D.stats.length) return;
      var ul = el('ul', 'stats', parent);
      D.stats.forEach(function (s) { el('li', null, ul, s); });
    }

    /** Builds a slide; `animate` false when stepping back (routes show their end state). */
    function render(s, animate) {
      var node = el('div', 'slide');
      var out = { node: node, duration: PHOTO, video: null, stop: function () {} };
      var card;

      if (s.type === 'title' || s.type === 'end') {
        backdrop(node, D.overview && D.overview.file);
        card = el('div', 'card', node);
        if (s.type === 'end') el('p', 'kicker', card, L('end', 'The end'));
        el('h1', null, card, D.title);
        if (D.subtitle) el('p', null, card, D.subtitle);
        if (s.type === 'title') statsList(card);
        out.duration = s.type === 'end' ? 0 : 5000;
      } else if (s.type === 'day') {
        backdrop(node, s.day.map && s.day.map.file);
        card = el('div', 'card', node);
        el('p', 'kicker', card, dayLabel(s.di));
        el('h2', null, card, s.day.title);
        if (s.day.places) el('p', null, card, s.day.places);
        if (s.day.summary) el('p', null, card, s.day.summary);
        out.duration = 4000;
      } else if (s.type === 'route') {
        var view = MapView(s.map, { animated: true, numbers: !s.overview });
        node.appendChild(view.root);
        var title = el('div', 'map-title', node);
        title.textContent = s.overview ? D.title : dayLabel(s.di) + ' · ' + s.day.title;
        if (s.stop != null && s.map.stops[s.stop] && s.map.stops[s.stop].name) {
          el('small', null, title, s.map.stops[s.stop].name);
        }
        var a = view.cum[Math.min(s.from, view.cum.length - 1)] || 0;
        var b = view.cum[Math.min(s.to, view.cum.length - 1)] || 0;
        var share = view.total > 0 ? (b - a) / view.total : 0;
        var ms = s.overview ? 9000 : Math.max(1800, Math.min(6000, 1200 + share * 9000));
        view.progress(a);
        var raf = 0;
        var finish = function () {
          view.progress(b);
          if (s.stop != null) {
            view.reveal(s.stop);
            view.highlight(s.stop);
          }
        };
        if (animate && b > a) {
          var t0 = 0;
          var step = function (t) {
            if (!t0) t0 = t;
            var f = Math.min(1, (t - t0) / ms);
            var eased = f < 0.5 ? 2 * f * f : 1 - Math.pow(-2 * f + 2, 2) / 2;
            view.progress(a + (b - a) * eased);
            if (f < 1) raf = requestAnimationFrame(step);
            else finish();
          };
          // Starts after the cross-fade, so the line begins where the eye already is.
          setTimeout(function () { raf = requestAnimationFrame(step); }, 600);
          out.duration = ms + 2200;
        } else {
          finish();
          out.duration = 2600;
        }
        out.stop = function () { cancelAnimationFrame(raf); };
      } else if (s.type === 'photo') {
        backdrop(node, s.entry.file);
        var img = el('img', 'photo', node);
        img.alt = '';
        img.src = s.entry.file;
        if (animate) {
          img.classList.add('kb');
          if (index % 2) img.classList.add('alt');
          img.style.setProperty('--dur', (PHOTO + 1500) + 'ms');
        }
        caption(node, s);
      } else if (s.type === 'video') {
        backdrop(node, s.entry.poster);
        var v = el('video', null, node);
        v.playsInline = true;
        v.preload = 'auto';
        v.poster = s.entry.poster || '';
        v.src = s.entry.file;
        out.video = v;
        out.duration = 0;   // advances when the video ends
        caption(node, s);
      } else if (s.type === 'text') {
        backdrop(node, s.day.map && s.day.map.file);
        var q = el('div', 'quote', node, s.entry.text);
        el('small', null, q, s.entry.time + ' · ' + stopName(s.day, s.entry.stop));
        out.duration = Math.min(15000, 4000 + s.entry.text.length * 55);
      }
      return out;
    }

    function caption(node, s) {
      el('div', 'caption', node, s.day.title + ' · ' + s.entry.time + ' · ' + stopName(s.day, s.entry.stop));
    }

    function preload(i) {
      var s = slides[i];
      if (!s) return;
      if (s.type === 'photo') new Image().src = s.entry.file;
      else if (s.type === 'route' || s.type === 'day') { if (s.map || (s.day && s.day.map)) new Image().src = (s.map || s.day.map).file; }
      else if (s.type === 'video' && s.entry.poster) new Image().src = s.entry.poster;
    }

    function go(i, animate) {
      if (!slides) return;
      i = Math.max(0, Math.min(slides.length - 1, i));
      clearTimeout(timer);
      var old = current;
      if (old) {
        old.stop();
        if (old.video) old.video.pause();
        old.node.classList.remove('in');
        setTimeout(function () { if (old.node.parentNode) old.node.parentNode.removeChild(old.node); }, 900);
      }
      index = i;
      current = render(slides[i], animate !== false);
      current.started = Date.now();
      stage.appendChild(current.node);
      // Forces a style pass so the opacity transition runs.
      void current.node.offsetWidth;
      current.node.classList.add('in');
      var s = slides[i];
      where.textContent = (s.di != null ? dayLabel(s.di) + ' · ' : '') + (i + 1) + ' / ' + slides.length;
      if (current.video) {
        var v = current.video;
        v.addEventListener('ended', function () { if (playing && current && current.video === v) go(index + 1); });
        if (playing) startVideo(v);
      }
      schedule(current.duration);
      preload(i + 1);
      preload(i + 2);
    }

    function startVideo(v) {
      var p = v.play();
      // Without a recent tap, browsers only autoplay muted.
      if (p && p.catch) p.catch(function () { v.muted = true; v.play().catch(function () {}); });
    }

    function schedule(ms) {
      clearTimeout(timer);
      if (playing && ms > 0) timer = setTimeout(function () { go(index + 1); }, ms);
    }

    function setPlaying(on) {
      playing = on;
      toggleButton.innerHTML = on ? '&#10074;&#10074;' : '&#9654;&#xFE0E;';
      toggleButton.setAttribute('aria-label', on ? L('pause', 'Pause') : L('play', 'Play'));
      if (!current) return;
      if (current.video) {
        if (on) startVideo(current.video);
        else current.video.pause();
        return;
      }
      if (on) {
        var left = current.left != null ? current.left : current.duration;
        current.started = Date.now() - (current.duration - left);
        current.left = null;
        schedule(Math.max(1500, left));
      } else {
        current.left = Math.max(0, current.duration - (Date.now() - current.started));
        clearTimeout(timer);
      }
    }

    function fullscreen() {
      var d = document;
      if (d.fullscreenElement || d.webkitFullscreenElement) {
        (d.exitFullscreen || d.webkitExitFullscreen).call(d);
      } else {
        var r = d.documentElement;
        var f = r.requestFullscreen || r.webkitRequestFullscreen;
        if (f) { try { var p = f.call(r); if (p && p.catch) p.catch(function () {}); } catch (e) { /* not allowed here */ } }
      }
    }

    function wake() {
      root.classList.remove('idle');
      clearTimeout(idleTimer);
      idleTimer = setTimeout(function () { root.classList.add('idle'); }, 2500);
    }

    function open(at) {
      slides = slides || build();
      root.hidden = false;
      document.body.classList.add('no-scroll');
      setPlaying(true);
      if (!document.fullscreenElement) fullscreen();
      if (navigator.wakeLock && navigator.wakeLock.request) {
        navigator.wakeLock.request('screen').then(function (l) { wakeLock = l; }).catch(function () {});
      }
      wake();
      go(at || 0);
    }

    function close() {
      clearTimeout(timer);
      if (current) {
        current.stop();
        if (current.video) current.video.pause();
      }
      current = null;
      stage.textContent = '';
      root.hidden = true;
      document.body.classList.remove('no-scroll');
      if (wakeLock) { wakeLock.release().catch(function () {}); wakeLock = null; }
      if (document.fullscreenElement && document.exitFullscreen) document.exitFullscreen().catch(function () {});
    }

    root.addEventListener('click', function (ev) {
      wake();
      var act = ev.target.closest && ev.target.closest('[data-act]');
      if (act) {
        var a = act.getAttribute('data-act');
        if (a === 'prev') go(index - 1, false);
        else if (a === 'next') go(index + 1);
        else if (a === 'toggle') setPlaying(!playing);
        else if (a === 'full') fullscreen();
        else if (a === 'close') close();
        return;
      }
      if (current && current.video && ev.target === current.video) return;
      // Tapping the left third goes back, anywhere else forward.
      if (ev.clientX < window.innerWidth / 3) go(index - 1, false);
      else go(index + 1);
    });
    root.addEventListener('mousemove', wake);

    return {
      open: open,
      isOpen: function () { return !root.hidden; },
      key: function (ev) {
        wake();
        switch (ev.key) {
          case 'ArrowRight': case 'PageDown': case ' ': case 'Enter': case 'MediaTrackNext':
            go(index + 1); break;
          case 'ArrowLeft': case 'PageUp': case 'MediaTrackPrevious':
            go(index - 1, false); break;
          case 'p': case 'P': case 'k': case 'K': case 'MediaPlayPause':
            setPlaying(!playing); break;
          case 'f': case 'F':
            fullscreen(); break;
          case 'Escape': case 'Backspace': case 'GoBack':
            close(); break;
          case 'Home':
            go(0); break;
          default:
            return;
        }
        ev.preventDefault();
      },
      slides: function () { return slides || (slides = build()); },
      go: go
    };
  })();

  document.addEventListener('keydown', function (ev) {
    if (Show.isOpen()) Show.key(ev);
    else if (Lightbox.isOpen()) Lightbox.key(ev.key);
    else if ((ev.key === 's' || ev.key === 'S') && !ev.metaKey && !ev.ctrlKey) Show.open(0);
  });

  renderStory();
  window.WaybookShow = Show;
  if (location.hash === '#show') Show.open(0);
})();
