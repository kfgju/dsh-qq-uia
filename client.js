window.__ModuleLoader__.load({
  id: '@local/dsh-qq-uia',
  factory(require) {
    const React = require('react')
    const h = React.createElement

    // 设置页在浏览器里，写不了文件；Host 那半边在 127.0.0.1 上开了个只读写的
    // 小接口，两边共用的真身是 state.json。端口可能被占，按同一串往下探。
    const PORTS = [17899, 17900, 17901, 17902, 17903]
    let BASE = null

    const boxStyle = {
      display: 'flex',
      flexDirection: 'column',
      gap: '8px',
      padding: '16px 0',
      maxWidth: '640px',
      color: 'inherit',
    }
    const labelStyle = { fontSize: '13px', fontWeight: 600 }
    const hintStyle = { fontSize: '12px', opacity: 0.65, lineHeight: 1.5 }
    const monoStyle = { fontFamily: 'monospace', fontSize: '12px', opacity: 0.7, wordBreak: 'break-all' }
    const areaStyle = {
      width: '100%',
      minHeight: '72px',
      boxSizing: 'border-box',
      padding: '8px 10px',
      borderRadius: '6px',
      border: '1px solid rgba(128,128,128,0.4)',
      background: 'transparent',
      color: 'inherit',
      fontFamily: 'inherit',
      fontSize: '13px',
      lineHeight: 1.5,
      resize: 'vertical',
    }
    const inputStyle = { ...areaStyle, minHeight: '0', width: '100%' }
    const rowStyle = { display: 'flex', gap: '8px', alignItems: 'center', flexWrap: 'wrap' }
    const footerStyle = {
      display: 'flex',
      flexDirection: 'column',
      gap: '8px',
      marginTop: '8px',
      paddingTop: '14px',
      borderTop: '1px solid rgba(128,128,128,0.25)',
    }
    const linkStyle = { fontSize: '13px', color: 'inherit', textDecoration: 'underline', textUnderlineOffset: '2px' }
    const buttonStyle = {
      padding: '6px 14px',
      borderRadius: '6px',
      border: '1px solid rgba(128,128,128,0.45)',
      background: 'transparent',
      color: 'inherit',
      fontFamily: 'inherit',
      fontSize: '13px',
      cursor: 'pointer',
    }

    const toLines = (list) => (list || []).join('\n')
    const fromLines = (text) => String(text || '')
      .split(/[\n,，]/)
      .map((s) => s.trim())
      .filter(Boolean)

    async function probe() {
      for (const port of PORTS) {
        try {
          const res = await fetch(`http://127.0.0.1:${port}/config`, { cache: 'no-store' })
          if (!res.ok) continue
          const data = await res.json()
          if (data && data.service === 'dsh-qq-uia') {
            BASE = `http://127.0.0.1:${port}`
            return data
          }
        } catch { /* 这个端口没人，试下一个 */ }
      }
      return null
    }

    function QQSettings() {
      const [chats, setChats] = React.useState('')
      const [owner, setOwner] = React.useState('')
      const [interval, setInterval_] = React.useState('20')
      const [kind, setKind] = React.useState('fish')
      const [url, setUrl] = React.useState('')
      const [log, setLog] = React.useState('')
      const [stateFile, setStateFile] = React.useState('')
      const [running, setRunning] = React.useState(false)
      const [status, setStatus] = React.useState('')
      const [busy, setBusy] = React.useState(false)
      const [version, setVersion] = React.useState('')
      const [repo, setRepo] = React.useState('')
      const [latest, setLatest] = React.useState('')
      const [checking, setChecking] = React.useState(false)

      const apply = (data) => {
        setChats(toLines(data.chats))
        setOwner(toLines(data.owner))
        setInterval_(String(data.intervalSec || 20))
        const sink = data.sink || {}
        setKind(sink.kind || 'fish')
        setUrl(sink.url || '')
        setLog(sink.log || '')
        if (data.stateFile) setStateFile(data.stateFile)
        if (data.version) setVersion(String(data.version))
        if (data.repo) setRepo(String(data.repo))
        setRunning(!!data.running)
      }

      const load = React.useCallback(async () => {
        setBusy(true)
        setStatus('')
        try {
          const data = await probe()
          if (!data) throw new Error(`端口 ${PORTS[0]}–${PORTS[PORTS.length - 1]} 上没找到 QQ 插件`)
          apply(data)
          setStatus(data.running ? '投递器在跑' : '投递器没在跑')
        } catch (error) {
          setStatus('读不到设置：' + (error && error.message ? error.message : error))
        } finally {
          setBusy(false)
        }
      }, [])

      React.useEffect(() => { load() }, [load])

      const save = React.useCallback(async () => {
        setBusy(true)
        setStatus('')
        try {
          if (!BASE) throw new Error('还没连上插件')
          const res = await fetch(BASE + '/config', {
            method: 'POST',
            headers: { 'content-type': 'application/json' },
            body: JSON.stringify({
              chats: fromLines(chats),
              owner: fromLines(owner),
              intervalSec: Number(interval) || 20,
              sink: { kind, url: url.trim(), log: log.trim() },
            }),
          })
          const data = await res.json()
          if (!res.ok) throw new Error(data.error || 'HTTP ' + res.status)
          apply(data)
          setStatus('已保存，投递器按新设置重启了')
        } catch (error) {
          setStatus('保存失败：' + (error && error.message ? error.message : error))
        } finally {
          setBusy(false)
        }
      }, [chats, owner, interval, kind, url, log])

      const selectStyle = { ...inputStyle, padding: '7px 10px' }
      const zipUrl = version && repo
        ? `https://github.com/${repo}/releases/download/v${version}/dsh-qq-uia-${version}.zip`
        : ''

      const checkLatest = React.useCallback(async () => {
        if (!repo) {
          setLatest('这个包没写 repository，查不到新版')
          return
        }
        setChecking(true)
        setLatest('')
        try {
          const res = await fetch(`https://api.github.com/repos/${repo}/releases/latest`, { cache: 'no-store' })
          if (!res.ok) throw new Error('HTTP ' + res.status)
          const data = await res.json()
          const tag = String(data.tag_name || '').replace(/^v/, '')
          if (!tag) throw new Error('没读到版本号')
          const cur = String(version || '').replace(/^v/, '')
          setLatest(tag === cur
            ? '已是最新（v' + tag + '）'
            : '有新版 v' + tag + '，装完重启 DSH')
        } catch (error) {
          setLatest('查不到：' + (error && error.message ? error.message : error))
        } finally {
          setChecking(false)
        }
      }, [repo, version])

      return h('div', { style: boxStyle },
        h('div', { style: hintStyle },
          '后台投递器只读白名单里的会话；每读到一条新话，就按「投递方式」送出去。改完点保存，投递器会按新设置重启一次。'),

        h('div', { style: labelStyle }, '白名单（一行一个会话名）'),
        h('textarea', {
          style: areaStyle,
          value: chats,
          spellCheck: false,
          placeholder: '好友名\n群名',
          onChange: (e) => setChats(e.target.value),
        }),

        h('div', { style: labelStyle }, '主人（这些人的话算「本人说的」，其余算外人，一行一个）'),
        h('textarea', {
          style: { ...areaStyle, minHeight: '48px' },
          value: owner,
          spellCheck: false,
          placeholder: '你自己的 QQ 昵称',
          onChange: (e) => setOwner(e.target.value),
        }),

        h('div', { style: labelStyle }, '投递方式'),
        h('select', {
          style: selectStyle,
          value: kind,
          onChange: (e) => setKind(e.target.value),
        },
          h('option', { value: 'fish' }, '大肥鱼的桥（POST /say {text, guest, speaker}）'),
          h('option', { value: 'http' }, '自定义地址（POST 一段 JSON）'),
          h('option', { value: 'log' }, '只写文件（不打扰任何人）'),
        ),

        kind === 'log'
          ? h(React.Fragment, null,
            h('div', { style: labelStyle }, '日志文件（留空就是状态目录里的 delivered.log）'),
            h('input', {
              style: inputStyle,
              value: log,
              spellCheck: false,
              placeholder: '',
              onChange: (e) => setLog(e.target.value),
            }),
          )
          : h(React.Fragment, null,
            h('div', { style: labelStyle }, '投递地址'),
            h('input', {
              style: inputStyle,
              value: url,
              spellCheck: false,
              placeholder: 'http://127.0.0.1:17888/say',
              onChange: (e) => setUrl(e.target.value),
            }),
            h('div', { style: hintStyle },
              kind === 'fish'
                ? '鱼包的桥默认在 17888；主人说的话不带 guest，别人的话带 guest 和 speaker。'
                : '每条消息 POST 一次：{text, chat, speaker, guest, at}，2xx 就算送达。'),
          ),

        h('div', { style: labelStyle }, '轮询间隔（秒）'),
        h('input', {
          style: { ...inputStyle, width: '120px' },
          type: 'number',
          min: 5,
          max: 600,
          value: interval,
          onChange: (e) => setInterval_(e.target.value),
        }),
        h('div', { style: hintStyle }, '5–600 秒。越长越省电，但对方发来的话发现得越慢。'),

        h('div', { style: rowStyle },
          h('button', { style: buttonStyle, disabled: busy, onClick: save }, busy ? '处理中…' : '保存'),
          h('button', { style: buttonStyle, disabled: busy, onClick: load }, '重新读取'),
          h('span', { style: hintStyle }, running ? '● 投递器在跑' : '○ 投递器没在跑'),
        ),
        status ? h('div', { style: hintStyle }, status) : null,
        stateFile ? h('div', { style: monoStyle }, 'state.json：' + stateFile) : null,

        h('div', { style: footerStyle },
          h('div', { style: labelStyle }, '安装包'),
          h('div', { style: rowStyle },
            h('span', { style: hintStyle }, version ? '当前 v' + version : '当前版本未知'),
            zipUrl
              ? h('a', { style: linkStyle, href: zipUrl, target: '_blank', rel: 'noreferrer' }, '下载 zip')
              : null,
            repo
              ? h('a', {
                style: linkStyle,
                href: `https://github.com/${repo}/releases`,
                target: '_blank',
                rel: 'noreferrer',
              }, 'Release')
              : null,
            repo
              ? h('a', {
                style: linkStyle,
                href: `https://github.com/${repo}`,
                target: '_blank',
                rel: 'noreferrer',
              }, '仓库')
              : null,
            h('button', { style: buttonStyle, disabled: checking, onClick: checkLatest },
              checking ? '查询中…' : '检查新版'),
          ),
          h('div', { style: hintStyle },
            '给别人装：把 zip 发过去，解压后跑 install.ps1，重启 DSH，再用 launch-qq.ps1 启动 QQ。'),
          latest ? h('div', { style: hintStyle }, latest) : null,
        ),
      )
    }

    return {
      inject: ['slots'],
      apply(ctx) {
        ctx.slots.inject('settings.section', () => ctx.slots.register({
          name: 'settings.section',
          id: 'qq-chat',
          order: 40,
          label: 'QQ 投递',
        }, QQSettings))
      },
    }
  },
})
