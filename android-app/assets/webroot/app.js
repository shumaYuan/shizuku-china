/* ============================================================
   shizuku兼容 · WebUI 逻辑
   作者：爱慕杰
   ============================================================ */

(function () {
  'use strict';

  var S = {
    moddir: '/data/adb/modules/shizuku_compat',
    info: {},
    data: null,
    busy: false
  };

  var $ = function (sel) { return document.querySelector(sel); };
  var toastTimer = 0;
  var syncTimer = 0;

  /* ---------------------------------------------------------- 基础工具 */

  function esc(str) {
    return String(str == null ? '' : str)
      .replace(/&/g, '&amp;')
      .replace(/</g, '&lt;')
      .replace(/>/g, '&gt;')
      .replace(/"/g, '&quot;')
      .replace(/'/g, '&#39;');
  }

  function toast(msg) {
    var el = $('#toast');
    el.textContent = msg;
    el.classList.add('show');
    clearTimeout(toastTimer);
    toastTimer = setTimeout(function () { el.classList.remove('show'); }, 2200);
  }

  function moduleInfo() {
    try {
      if (window.ksu && typeof ksu.moduleInfo === 'function') {
        var r = ksu.moduleInfo();
        return typeof r === 'string' ? JSON.parse(r) : (r || {});
      }
    } catch (e) { /* ignore */ }
    return {};
  }

  /* 兼容不同版本 KernelSU 的 exec 接口：ksu.exec(cmd, optionsJson, callbackName) */
  function exec(command) {
    return new Promise(function (resolve, reject) {
      if (!window.ksu || typeof ksu.exec !== 'function') {
        reject(new Error('请在 KernelSU 管理器的模块页面中打开'));
        return;
      }
      var name = '__ksu_cb_' + Date.now() + '_' + Math.floor(Math.random() * 1e6);
      var settled = false;

      window[name] = function (errno, stdout, stderr) {
        settled = true;
        try { delete window[name]; } catch (e) { window[name] = undefined; }
        resolve({ errno: errno, stdout: stdout || '', stderr: stderr || '' });
      };

      try {
        ksu.exec(command, '{}', name);
      } catch (e) {
        try { delete window[name]; } catch (e2) { /* ignore */ }
        reject(e);
        return;
      }

      setTimeout(function () {
        if (!settled) {
          try { delete window[name]; } catch (e) { /* ignore */ }
          reject(new Error('执行超时'));
        }
      }, 90000);
    });
  }

  /* 全屏「请稍候」：命令期间盖住页面，结束后回到原来的界面，不重载 DOM */
  var pendingOps = 0;
  var maskShownAt = 0;
  var maskHideTimer = null;

  function maskOn() {
    pendingOps++;
    if (pendingOps === 1) {
      clearTimeout(maskHideTimer);
      maskShownAt = Date.now();
      var m = $('#loadingMask');
      if (m) m.hidden = false;
    }
  }

  function maskOff() {
    if (pendingOps > 0) pendingOps--;
    if (pendingOps === 0) {
      var wait = Math.max(0, 320 - (Date.now() - maskShownAt));
      clearTimeout(maskHideTimer);
      maskHideTimer = setTimeout(function () {
        if (pendingOps === 0) {
          var m = $('#loadingMask');
          if (m) m.hidden = true;
        }
      }, wait);
    }
  }

  function sh(args) {
    maskOn();
    return exec('sh ' + S.moddir + '/bin/webui.sh ' + args).then(function (r) {
      maskOff();
      return r;
    }, function (e) {
      maskOff();
      throw e;
    });
  }

  function parseJson(text) {
    var start = text.indexOf('{');
    var end = text.lastIndexOf('}');
    if (start < 0 || end <= start) return null;
    try { return JSON.parse(text.slice(start, end + 1)); } catch (e) { return null; }
  }

  /* ---------------------------------------------------------- 弹层 */

  function sheet(opts) {
    var overlay = $('#overlay');
    $('#sheetTitle').textContent = opts.title || '提示';

    var body = $('#sheetBody');
    if (opts.html) {
      body.innerHTML = opts.html;
    } else {
      body.textContent = opts.text || '';
    }

    $('#sheetCancel').textContent = opts.cancelText || '取消';
    $('#sheetOk').textContent = opts.okText || '确定';
    $('#sheetCancel').style.display = opts.hideCancel ? 'none' : '';
    $('#sheetOk').style.display = opts.hideOk ? 'none' : '';

    overlay.hidden = false;

    $('#sheetOk').onclick = function () {
      overlay.hidden = true;
      if (opts.onOk) opts.onOk();
    };
    $('#sheetCancel').onclick = function () {
      overlay.hidden = true;
      if (opts.onCancel) opts.onCancel();
    };
  }

  /* ---------------------------------------------------------- 渲染 */

  function isOn(app) {
    if (app.selected === 1) return true;
    if (app.selected === 0) return false;
    return !!(S.data && S.data.autoNew);
  }

  function letterAvatar(name) {
    var s = String(name || '');
    var ch = s.trim().charAt(0).toUpperCase() || '?';
    var h = 0;
    for (var i = 0; i < s.length; i++) h = (h * 31 + s.charCodeAt(i)) % 360;
    return '<div class="app-icon letter" style="background:linear-gradient(135deg,hsl(' + h +
      ',58%,46%),hsl(' + ((h + 40) % 360) + ',55%,34%))">' + esc(ch) + '</div>';
  }

  function badgeHtml(app) {
    var html = '';
    if (app.granted === 1) html += '<span class="tag ok">已授权</span>';
    else if (app.granted === 0) html += '<span class="tag off">未授权</span>';
    else html += '<span class="tag unknown">状态未知</span>';
    if (app.sys) html += '<span class="tag sys">系统</span>';
    return html;
  }

  function rowHtml(app) {
    var on = isOn(app);
    var icon = app.icon
      ? '<img class="app-icon" src="data:image/png;base64,' + app.icon + '" alt="">'
      : letterAvatar(app.label || app.pkg);

    return '<div class="app" data-pkg="' + esc(app.pkg) + '">' +
      icon +
      '<div class="app-main">' +
        '<div class="app-name">' + esc(app.label || app.pkg) + '</div>' +
        '<div class="app-pkg">' + esc(app.pkg) + '</div>' +
        '<div class="app-badges">' + badgeHtml(app) + '</div>' +
      '</div>' +
      '<label class="switch"><input type="checkbox" data-pkg="' + esc(app.pkg) + '"' +
        (on ? ' checked' : '') + '><i></i></label>' +
    '</div>';
  }

  function renderList() {
    var apps = (S.data && S.data.apps) || [];
    var list = $('#appList');
    $('#appCount').textContent = String(apps.length);

    if (!apps.length) {
      list.innerHTML = '<div class="empty"><b>没有需要授权的应用</b>' +
        '只有声明了 <code>moe.shizuku.manager.permission.API_V23</code> 的应用会出现在这里。</div>';
      return;
    }

    var html = '';
    for (var i = 0; i < apps.length; i++) html += rowHtml(apps[i]);
    list.innerHTML = html;

    updateAllButton();
  }

  function updateAllButton() {
    var apps = (S.data && S.data.apps) || [];
    var allOn = apps.length > 0 && apps.every(isOn);
    $('#btnAll').textContent = allOn ? '全不选' : '全选';
  }

  function renderStatus() {
    var d = S.data;
    if (!d) return;

    var apps = d.apps || [];
    var granted = 0;
    for (var i = 0; i < apps.length; i++) if (apps[i].granted === 1) granted++;

    var sz = d.shizuku || {};
    var title = $('#stService');
    var sub = $('#stServiceSub');
    var ava = $('#avaService');

    var bundled = (S.flags && S.flags.bundled) || '';
    var hasApk = S.flags ? !!S.flags.apk : true;

    if (!sz.installed) {
      title.textContent = hasApk ? '正在准备内置 Shizuku' : '内置 Shizuku 缺失';
      sub.textContent = hasApk
        ? '模块会自己装好并启动，不用你手动装'
        : 'APK 没随模块装上，请重装模块包';
      ava.textContent = '!';
      ava.className = 'ava warn';
    } else if (sz.running) {
      title.textContent = 'Shizuku 正在运行';
      sub.textContent = '内置 ' + (bundled || sz.version || '—') + ' · 已授权 ' + granted + ' 个应用';
      ava.textContent = '✓';
      ava.className = 'ava ok';
    } else {
      title.textContent = 'Shizuku 未运行';
      sub.textContent = '授权已保存 · 守护会自动拉起，也可点下面按钮';
      ava.textContent = '!';
      ava.className = 'ava warn';
    }

    var btnRestart = $('#btnRestart');
    if (btnRestart) btnRestart.textContent = sz.running ? '重启 Shizuku' : '启动 Shizuku';

    $('#stGranted').textContent = '已授权 ' + granted + ' / ' + apps.length + ' 个应用';
    $('#stGrantedSub').textContent = apps.length
      ? '下面每个应用都有独立开关'
      : '还没有发现对接 Shizuku 的应用';

    $('#avaGranted').textContent = granted > 0 ? '✓' : '◎';
    $('#avaGranted').className = 'ava' + (granted > 0 ? ' ok' : '');

    $('#swEnabled').checked = !!d.enabled;
    $('#swAutoNew').checked = !!d.autoNew;
    $('#swRestart').checked = !!d.restartApp;
    $('#swAutoSync').checked = d.autoSync === undefined ? true : !!d.autoSync;

    var mode = $('#chipMode');
    if (d.mode === 'dex') {
      mode.textContent = '引擎正常';
      mode.className = '';
    } else {
      mode.textContent = '降级模式';
      mode.className = 'warn';
    }
  }

  function renderNotice() {
    var d = S.data;
    if (!d) return;
    var sz = d.shizuku || {};
    var text = '';

    if (!sz.installed) {
      text = '模块正在安装自带的 Shizuku，稍等一会儿点 ↻ 刷新即可。';
    } else if (!sz.running) {
      text = 'Shizuku 服务没在跑，应用暂时用不了。守护会自动拉起它，也可以点下面「启动 Shizuku」。';
    } else if (d.mode !== 'dex') {
      text = '应用信息引擎未就绪，暂时只能显示包名。授权功能不受影响。';
    }

    var el = $('#notice');
    if (text) {
      el.textContent = text;
      el.hidden = false;
    } else {
      el.hidden = true;
    }
  }

  function renderPending() {
    $('#syncBar').hidden = !(S.data && S.data.pendingSync);
  }

  function render() {
    renderStatus();
    renderNotice();
    renderPending();
    renderList();
  }

  function renderError(msg) {
    $('#stService').textContent = '读取状态失败';
    $('#stServiceSub').textContent = '点右上角 ≡ 看运行日志，或点 ↻ 重试';
    $('#avaService').textContent = '!';
    $('#avaService').className = 'ava warn';

    $('#stGranted').textContent = '应用列表没读出来';
    $('#stGrantedSub').textContent = '授权引擎本身不受影响';
    $('#avaGranted').textContent = '!';
    $('#avaGranted').className = 'ava warn';

    $('#appList').innerHTML = '<div class="empty"><b>读取失败</b>' + esc(msg) +
      '<br>点右上角 ≡ 可以看运行日志</div>';

    var mode = $('#chipMode');
    mode.textContent = '读取异常';
    mode.className = 'warn';
  }

  /* ---------------------------------------------------------- 数据 */

  /* 上次的状态先垫上，打开页面立刻有内容，不用盯黑屏 */
  function readCache() {
    try {
      var raw = localStorage.getItem('szc_state_v209');
      if (!raw) return null;
      var box = JSON.parse(raw);
      if (!box || !box.t || Date.now() - box.t > 300000) return null;
      return parseJson(box.j);
    } catch (e) { return null; }
  }

  function writeCache(text) {
    try { localStorage.setItem('szc_state_v209', JSON.stringify({ t: Date.now(), j: text })); } catch (e) {}
  }

  function load(force) {
    if (S.busy) return Promise.resolve();
    S.busy = true;
    setToolsDisabled(true);

    return sh(force ? 'refresh' : 'state').then(function (r) {
      var json = parseJson(r.stdout);
      if (!json) throw new Error(r.stderr || '模块没有返回数据');
      S.data = json;
      if (!force) writeCache(r.stdout);
      render();
    }).catch(function (e) {
      renderError(e && e.message ? e.message : String(e));
      toast('读取失败：' + (e && e.message ? e.message : e));
    }).then(function () {
      S.busy = false;
      setToolsDisabled(false);
    });
  }

  function setToolsDisabled(disabled) {
    var ids = ['#btnRefresh', '#btnApply', '#btnRestart'];
    for (var i = 0; i < ids.length; i++) {
      var el = $(ids[i]);
      if (el) el.disabled = disabled;
    }
  }

  function findApp(pkg) {
    var apps = (S.data && S.data.apps) || [];
    for (var i = 0; i < apps.length; i++) {
      if (apps[i].pkg === pkg) return apps[i];
    }
    return null;
  }

  function updateRowBadge(pkg) {
    var app = findApp(pkg);
    if (!app) return;
    var row = document.querySelector('.app[data-pkg="' + pkg + '"]');
    if (row) {
      var box = row.querySelector('.app-badges');
      if (box) box.innerHTML = badgeHtml(app);
    }

    var apps = S.data.apps || [];
    var granted = 0;
    for (var i = 0; i < apps.length; i++) if (apps[i].granted === 1) granted++;
    $('#stGranted').textContent = '已授权 ' + granted + ' / ' + apps.length + ' 个应用';
  }

  /* ---------------------------------------------------------- 同步 Shizuku */

  /* Shizuku 只在启动时读权限：改完等用户停手再重启一次，避免连续重启 */
  function requestSync() {
    if (!S.data || !S.data.shizuku || !S.data.shizuku.running) return;
    if (!S.data.autoSync) {
      S.data.pendingSync = 1;
      renderPending();
      return;
    }
    clearTimeout(syncTimer);
    syncTimer = setTimeout(function () { doSync(); }, 1600);
  }

  function doSync() {
    return sh('restart-shizuku').then(function (r) {
      var msg = (r.stdout || '').trim();
      if (S.data) S.data.pendingSync = 0;
      renderPending();
      toast(msg || '已重启 Shizuku');
      return load(false);
    }).catch(function (e) {
      toast('重启 Shizuku 失败：' + (e.message || e));
    });
  }

  /* ---------------------------------------------------------- 交互 */

  function bindSwitches() {
    $('#swEnabled').addEventListener('change', function (e) {
      var on = e.target.checked;
      if (!S.data) { e.target.checked = !on; toast('状态还没读出来，先点刷新'); return; }
      S.data.enabled = on ? 1 : 0;
      toast(on ? '正在按名单授权…' : '已关闭自动授权');
      sh('set enabled ' + (on ? 1 : 0)).then(function (r) {
        if (r.errno !== 0) throw new Error(r.stderr || '设置失败');
        if (on) {
          toast('已开启自动授权');
          return load(false);
        }
      }).catch(function (err) {
        e.target.checked = !on;
        S.data.enabled = on ? 0 : 1;
        toast('设置失败：' + (err.message || err));
      });
    });

    $('#swAutoNew').addEventListener('change', function (e) {
      var on = e.target.checked;
      if (!S.data) { e.target.checked = !on; toast('状态还没读出来，先点刷新'); return; }
      S.data.autoNew = on ? 1 : 0;
      sh('set auto_new ' + (on ? 1 : 0)).then(function (r) {
        if (r.errno !== 0) throw new Error(r.stderr || '设置失败');
        renderList();
        toast(on ? '新应用将默认授权' : '新应用不再默认授权');
      }).catch(function (err) {
        e.target.checked = !on;
        S.data.autoNew = on ? 0 : 1;
        toast('设置失败：' + (err.message || err));
      });
    });

    $('#swRestart').addEventListener('change', function (e) {
      var on = e.target.checked;
      if (!S.data) { e.target.checked = !on; toast('状态还没读出来，先点刷新'); return; }
      S.data.restartApp = on ? 1 : 0;
      sh('set restart_app ' + (on ? 1 : 0)).then(function (r) {
        if (r.errno !== 0) throw new Error(r.stderr || '设置失败');
        toast(on ? '授权后将重启目标应用' : '已关闭自动重启');
      }).catch(function (err) {
        e.target.checked = !on;
        S.data.restartApp = on ? 0 : 1;
        toast('设置失败：' + (err.message || err));
      });
    });

    $('#swAutoSync').addEventListener('change', function (e) {
      var on = e.target.checked;
      if (!S.data) { e.target.checked = !on; toast('状态还没读出来，先点刷新'); return; }
      S.data.autoSync = on ? 1 : 0;
      sh('set auto_sync ' + (on ? 1 : 0)).then(function (r) {
        if (r.errno !== 0) throw new Error(r.stderr || '设置失败');
        toast(on ? '改动后将自动重启 Shizuku' : '已关闭自动重启');
      }).catch(function (err) {
        e.target.checked = !on;
        S.data.autoSync = on ? 0 : 1;
        toast('设置失败：' + (err.message || err));
      });
    });
  }

  function bindBootSwitches() {
    var boot = $('#swBoot');
    if (boot) boot.addEventListener('change', function (e) {
      var on = e.target.checked;
      if (!S.flags) { e.target.checked = !on; toast('状态还没读出来，先点刷新'); return; }
      S.flags.bootStart = on ? 1 : 0;
      sh('set boot_start ' + (on ? 1 : 0)).then(function (r) {
        if (r.errno !== 0) throw new Error(r.stderr || '设置失败');
        toast(on ? '开机会自动启动 Shizuku' : '开机不再自动启动');
      }).catch(function (err) {
        e.target.checked = !on;
        S.flags.bootStart = on ? 0 : 1;
        toast('设置失败：' + (err.message || err));
      });
    });

    var keep = $('#swKeep');
    if (keep) keep.addEventListener('change', function (e) {
      var on = e.target.checked;
      if (!S.flags) { e.target.checked = !on; toast('状态还没读出来，先点刷新'); return; }
      S.flags.keepAlive = on ? 1 : 0;
      sh('set keep_alive ' + (on ? 1 : 0)).then(function (r) {
        if (r.errno !== 0) throw new Error(r.stderr || '设置失败');
        toast(on ? 'Shizuku 被关掉会自动拉回' : '已关闭常驻保活');
      }).catch(function (err) {
        e.target.checked = !on;
        S.flags.keepAlive = on ? 0 : 1;
        toast('设置失败：' + (err.message || err));
      });
    });
  }

  /* 读取内置 Shizuku 的两个开关（不走 dex，轻量） */
  function loadFlags() {
    return sh('flags').then(function (r) {
      var f = parseJson(r.stdout);
      if (!f) return;
      S.flags = f;
      if ($('#swBoot')) $('#swBoot').checked = f.bootStart === 1 || f.bootStart === '1';
      if ($('#swKeep')) $('#swKeep').checked = f.keepAlive === 1 || f.keepAlive === '1';
      if (S.data) renderStatus();
    }).catch(function () { /* 忽略 */ });
  }

  function bindList() {
    $('#appList').addEventListener('change', function (e) {
      var input = e.target;
      if (!input || input.type !== 'checkbox') return;
      var pkg = input.getAttribute('data-pkg');
      if (!pkg) return;
      if (!S.data) { input.checked = !input.checked; toast('状态还没读出来，先点刷新'); return; }

      var on = input.checked;
      var app = findApp(pkg);
      var row = input.closest('.app');
      if (row) row.classList.add('pending');
      input.disabled = true;

      sh('setapp ' + pkg + ' ' + (on ? 1 : 0)).then(function (r) {
        if (r.errno !== 0) throw new Error(r.stderr || '操作失败');
        if (app) {
          app.selected = on ? 1 : 0;
          app.granted = on ? 1 : 0;
        }
        updateRowBadge(pkg);
        updateAllButton();
        requestSync();
        toast(on ? ('已授权 ' + (app ? app.label : pkg)) : ('已取消 ' + (app ? app.label : pkg)));
      }).catch(function (err) {
        input.checked = !on;
        toast('操作失败：' + (err.message || err));
      }).then(function () {
        if (row) row.classList.remove('pending');
        input.disabled = false;
      });
    });

    $('#btnAll').addEventListener('click', function () {
      var apps = (S.data && S.data.apps) || [];
      var allOn = apps.length > 0 && apps.every(isOn);
      var target = allOn ? 0 : 1;
      var btn = $('#btnAll');
      btn.disabled = true;
      btn.textContent = '处理中…';

      sh('setall ' + target).then(function (r) {
        if (r.errno !== 0) throw new Error(r.stderr || '操作失败');
        for (var i = 0; i < apps.length; i++) {
          apps[i].selected = target;
          apps[i].granted = target;
        }
        renderList();
        requestSync();
        toast(target ? '已全部授权' : '已全部取消');
      }).catch(function (err) {
        toast('操作失败：' + (err.message || err));
      }).then(function () {
        btn.disabled = false;
        updateAllButton();
      });
    });
  }

  function bindTools() {
    $('#btnSync').addEventListener('click', function () {
      toast('正在重启 Shizuku…');
      doSync();
    });

    $('#btnRefresh').addEventListener('click', function () {
      toast('正在重新扫描应用…');
      load(true).then(function () { toast('列表已刷新'); });
    });

    $('#btnApply').addEventListener('click', function () {
      var btn = $('#btnApply');
      btn.disabled = true;
      sh('apply').then(function (r) {
        if (r.errno !== 0) throw new Error(r.stderr || '执行失败');
        return load(false);
      }).then(function () {
        toast('已按名单补齐授权，稍等一下生效');
      }).catch(function (err) {
        toast('执行失败：' + (err.message || err));
      }).then(function () {
        btn.disabled = false;
      });
    });

    $('#btnRestart').addEventListener('click', function () {
      sheet({
        title: '重启 Shizuku 服务？',
        text: '重启后 Shizuku 会重新读取运行时权限，新授权的应用会立刻出现在 Shizuku 的授权列表里。\n正在使用 Shizuku 的应用可能需要重新打开。',
        okText: '重启',
        onOk: function () {
          toast('正在重启 Shizuku…');
          sh('restart-shizuku').then(function (r) {
            var msg = (r.stdout || '').trim() || (r.errno === 0 ? '已重启' : '重启失败');
            if (S.data) S.data.pendingSync = 0;
            renderPending();
            if (r.errno !== 0) msg += '\n\n点下面「诊断 / 一键修复」可以看具体原因。';
            sheet({ title: r.errno === 0 ? '重启结果' : '启动失败', text: msg, hideCancel: true, okText: '知道了' });
            setTimeout(function () { load(false); }, 1200);
          }).catch(function (err) {
            toast('重启失败：' + (err.message || err));
          });
        }
      });
    });

    $('#btnLog').addEventListener('click', function () {
      sh('log').then(function (r) {
        var text = (r.stdout || '').trim();
        if (!text) text = '暂无日志';
        sheet({
          title: '运行日志',
          html: '<pre>' + esc(text) + '</pre>',
          hideCancel: true,
          okText: '关闭'
        });
      }).catch(function (err) {
        toast('读取失败：' + (err.message || err));
      });
    });
  }

  /* ---------------------------------------------------------- 源码与赞赏 */

  function config() {
    return window.SHIZUKU_COMPAT || {};
  }

  /* 用 am start 打开系统默认浏览器（WebView 里 window.open 经常被拦） */
  function openBrowser(url) {
    if (!window.ksu || typeof ksu.exec !== 'function') {
      window.open(url, '_blank');
      return Promise.resolve();
    }
    var safe = String(url).replace(/['"\\\s]/g, '');
    return exec("am start -a android.intent.action.VIEW -d '" + safe + "'")
      .then(function (r) {
        var out = (r.stderr || '') + (r.stdout || '');
        if (r.errno !== 0 || /Error|Exception|unable to resolve/i.test(out)) {
          throw new Error(out.trim() || '系统没有可用的浏览器');
        }
      })
      .catch(function (e) {
        var opened = false;
        try { opened = !!window.open(url, '_blank'); } catch (e2) { opened = false; }
        if (!opened) throw e;
      });
  }

  /* 了解 Shizuku：源码 / 下载（下载按钮走 root 直接装到桌面） */
  function bindAboutShizuku() {
    var btn = $('#btnAboutShizuku');
    if (!btn) return;

    btn.addEventListener('click', function () {
      sheet({
        title: '了解 Shizuku',
        html: '<p>Shizuku 是 Rikka 开源的权限管理服务。<br>官方 13.6.0 原包已经放在模块里，服务直接用模块里的文件启动，桌面不会装任何东西。</p>' +
          '<div class="about-actions">' +
          '<button class="pill tonal" id="btnShizukuSrc">获取 Shizuku 源代码</button>' +
          '<button class="pill filled" id="btnShizukuInstall">启用内置 Shizuku</button>' +
          '</div>' +
          '<p class="dim" style="margin-top:12px">说明：桌面入口全部关闭，但 Shizuku 包本身仍在系统里注册着，第三方应用靠它连接服务，包管理器（MT 等）能看到，这一点无法隐藏。</p>',
        cancelText: '关闭',
        hideOk: true
      });

      var src = $('#btnShizukuSrc');
      if (src) src.addEventListener('click', function () {
        openBrowser('https://github.com/RikkaApps/Shizuku').catch(function () {
          toast('没能打开浏览器，地址：https://github.com/RikkaApps/Shizuku');
        });
      });

      var inst = $('#btnShizukuInstall');
      if (inst) inst.addEventListener('click', function () {
        inst.disabled = true;
        toast('正在用模块内置文件启动 Shizuku…');
        sh('enable-embedded').then(function (r) {
          var text = (r.stdout || '').trim() || (r.errno === 0 ? '已在运行' : '启动失败');
          $('#overlay').hidden = true;
          sheet({ title: r.errno === 0 ? '内置 Shizuku' : '启动失败', text: text, hideCancel: true, okText: '知道了' });
          load(false);
        }).catch(function (e) {
          toast('安装失败：' + (e.message || e));
        }).then(function () { inst.disabled = false; });
      });
    });
  }

  function bindSource() {
    var btn = $('#btnSource');
    if (!btn) return;
    btn.addEventListener('click', function () {
      var url = (config().repo || '').trim();
      if (!url) {
        toast('仓库地址还没填，先看 README');
        return;
      }
      if (!/^https?:\/\//i.test(url)) {
        toast('仓库地址不是 http(s) 链接');
        return;
      }
      btn.disabled = true;
      openBrowser(url).catch(function () {
        toast('没能打开浏览器，地址：' + url);
      }).then(function () {
        btn.disabled = false;
      });
    });
  }

  /* 诊断 / 修复：手机上出问题时先点这里 */
  function bindDiag() {
    var btn = $('#btnDiag');
    if (!btn) return;

    btn.addEventListener('click', function () {
      toast('正在收集诊断信息…');
      sh('diag').then(function (r) {
        var text = (r.stdout || '').trim() || (r.stderr || '').trim() || '没有输出';
        sheet({
          title: '诊断信息',
          text: text,
          cancelText: '关闭',
          okText: '一键修复',
          onOk: function () { askRepair(); }
        });
      }).catch(function (err) {
        toast('诊断失败：' + (err.message || err));
      });
    });

    function askRepair() {
      sheet({
        title: '一键修复？',
        text: '会强制重装内置 Shizuku，再重新启动服务。过程中不会动你的应用数据和授权名单。',
        okText: '开始修复',
        onOk: function () {
          toast('正在修复，约 10 秒…');
          btn.disabled = true;
          sh('repair').then(function (r) {
            var text = (r.stdout || '').trim() || (r.stderr || '').trim() || '没有输出';
            sheet({ title: '修复结果', text: text, hideCancel: true, okText: '知道了' });
            setTimeout(function () { load(true); }, 800);
          }).catch(function (err) {
            sheet({ title: '修复失败', text: String(err && err.message || err), hideCancel: true, okText: '知道了' });
          }).then(function () {
            btn.disabled = false;
          });
        }
      });
    }
  }

  function donateHtml() {
    var items = config().donate || [];
    var html = '<div class="qr-pop">';
    for (var i = 0; i < items.length; i++) {
      html += '<div class="qr-pop-item">' +
        '<img src="' + esc(items[i].src) + '" alt="">' +
        '<span>' + esc(items[i].label) + '</span></div>';
    }
    html += '</div><div class="qr-pop-tip">纯属自愿，不影响任何功能</div>';
    return html;
  }

  function openDonate() {
    if (!(config().donate || []).length) return;
    sheet({
      title: '赞赏码',
      html: donateHtml(),
      cancelText: '取消',
      okText: '不再提示',
      onOk: function () {
        sh('donate never').catch(function () { /* 忽略 */ });
      }
    });
  }

  function bindDonate() {
    var bar = $('#btnDonateBar');
    if (bar) bar.addEventListener('click', openDonate);
  }

  /* 进页面弹一次；点"取消"后每两次进页面弹一次，"不再提示"后就再也不弹 */
  function autoDonate() {
    sh('donate hit').then(function (r) {
      var d = parseJson(r.stdout);
      if (d && (d.show === 1 || d.show === '1')) openDonate();
    }).catch(function () { /* 忽略 */ });
  }

  /* ---------------------------------------------------------- 启动 */

  function boot() {
    S.info = moduleInfo();
    if (S.info && S.info.id) {
      S.moddir = '/data/adb/modules/' + S.info.id;
    }
    if (S.info && S.info.version) {
      $('#chipVer').textContent = S.info.version;
    }

    bindSource();
    bindDiag();
    bindAboutShizuku();
    bindDonate();

    if (!window.ksu || typeof ksu.exec !== 'function') {
      $('#chipMode').textContent = '未连接';
      $('#chipMode').className = 'warn';
      $('#stService').textContent = '请从 KernelSU 打开';
      $('#stServiceSub').textContent = '这个页面需要 KernelSU 的 WebUI 才能拿到 root';
      $('#appList').innerHTML = '<div class="empty"><b>没有 root 权限</b>' +
        '请到 KernelSU 管理器 → 模块 → shizuku兼容 → 打开。</div>';
      return;
    }

    bindSwitches();
    bindBootSwitches();
    loadFlags();
    bindList();
    bindTools();

    var cached = readCache();
    if (cached) { S.data = cached; render(); }

    load(false).then(function () { autoDonate(); });
  }

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', boot);
  } else {
    boot();
  }
})();
