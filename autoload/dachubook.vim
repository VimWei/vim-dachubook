" dachubook ---------------------------------------------------------------{{{1
" 把 Markdown 笔记排成一本可打印的 PDF 书。
"
" 本文件是**薄包装**：只负责取当前文件路径、拼命令行、异步执行。
" 渲染管线在 DachuBook 里（独立 CLI），插件不做任何 Markdown 解析。
"
" 入口命令在 plugin/dachubook.vim：
"   :DachuBookPage   当前文件 → 单页 PDF
"   :DachuBookTree   当前文件作为入口 → 目录树 PDF（整本书）
"
" 配置（vimrc，都可选）：
"   g:dachubook_cmd       DachuBook 可执行文件，默认 "dachubook"
"   g:dachubook_output    产物目录，默认 <wiki_root>/.output
"
" 默认配置固定为 <配置目录>/config.yaml，配置目录由 `dachubook config-dir`
" 给出（~/.config/dachubook）。某个笔记集要换一套配置，就把配置放进
" 配置目录，再把名字交给命令：
"
"   :DachuBookTree cookbook   → ~/.config/dachubook/cookbook.yaml
"   :DachuBookPage cookbook   → 同一份配置（纸张、封面等都生效）
"   :DachuBookTree ~/x.yaml   → 带路径就直接用这份
"
" 配置文件**不放进 wiki**，笔记目录保持纯笔记。
"
" 入口正文印不印由配置的 source.entry_content 决定（默认 keep）：纯索引页
" （只有链接列表的入口，如 `土豆丝.md`）在配置里写 drop，免得索引与目录重复；
" 文章型入口（如 `vimel-org.md`）保持 keep，正文与链接注解才不会丢。
"
" 产物：<output>/<文件名>，文件名由配置决定。
"   配置写了 output.name 就用它；留空则用入口文件名。
"   例如 Health/香煎羊排.md 默认 → c:/Vimel/wiki/.output/香煎羊排.pdf
"   同名文件会互相覆盖——wiki 里的文件名本来就要求唯一。
"
" 依赖：DachuBook（uv 安装）；排版运行时 Pango / GTK 随 WeasyPrint 一起装。
" 见 https://gitea.vimel.org/Vimel/DachuBook

" 可执行文件：每次现取，改 g:dachubook_cmd 后不必重载插件
function! s:Cmd() abort
    return get(g:, 'dachubook_cmd', 'dachubook')
endfunction

" 配置目录：问程序要，不自己猜平台差异 -------------------------------{{{1
" 成功取到就缓存，免得补全时反复起子进程。
let s:config_dir = ''

function! s:ConfigDir() abort
    if !empty(s:config_dir)
        return s:config_dir
    endif
    let l:out = system(s:Cmd() . ' config-dir')
    if v:shell_error != 0
        return ''
    endif
    let s:config_dir = substitute(l:out, '[\r\n]\+$', '', '')
    return s:config_dir
endfunction

function! s:ConfigPath() abort
    let l:dir = s:ConfigDir()
    return empty(l:dir) ? '' : l:dir . '/config.yaml'
endfunction

" 首次运行：生成默认配置 -----------------------------------------------{{{1
function! s:EnsureConfig() abort
    let l:config = s:ConfigPath()
    if empty(l:config)
        echohl ErrorMsg
        echomsg 'DachuBook: 找不到 ' . s:Cmd() . '，请确认已安装并在 PATH 中'
        echohl None
        return ''
    endif
    if filereadable(l:config)
        return l:config
    endif
    call system(s:Cmd() . ' init')
    if filereadable(l:config)
        echomsg 'DachuBook: 已生成默认配置 ' . l:config . '（可按需修改）'
        return l:config
    endif
    echohl ErrorMsg
    echomsg 'DachuBook: 无法生成配置 ' . l:config
    echohl None
    return ''
endfunction

" 产物目录 -------------------------------------------------------------{{{1
" 只给目录，文件名由 CLI 决定：配置里的 output.name，留空则用入口文件名。
" 插件不再拼 `<入口名>.pdf`——否则会盖掉 profile 里配的文件名。
function! s:OutputDir() abort
    let l:dir = get(g:, 'dachubook_output', '')
    if empty(l:dir)
        let l:root = get(g:, 'wiki_root', expand('~/wiki/'))
        let l:dir = substitute(l:root, '[/\\]$', '', '') . '/.output'
    endif
    let l:dir = expand(l:dir)
    if !isdirectory(l:dir)
        call mkdir(l:dir, 'p')
    endif
    return l:dir
endfunction

" 拼命令行 -------------------------------------------------------------{{{1
" `profile` 为空 → 不带配置参数，CLI 用 <配置目录>/config.yaml；
" 非空 → 原样交给 --profile，由 CLI 区分「配置名」与「路径」。
function! s:BuildArgs(profile, mode, dir) abort
    let l:parts = [s:Cmd(), 'build']
    if !empty(a:profile)
        let l:parts += ['--profile', shellescape(a:profile)]
    endif
    let l:parts += ['--entry', shellescape(expand('%:p'))]
    let l:parts += ['--mode', a:mode]
    let l:parts += ['--output-dir', shellescape(a:dir)]
    return join(l:parts, ' ')
endfunction

" 执行 -------------------------------------------------------------{{{1
function! s:Run(mode, label, profile) abort
    if expand('%:e') !=# 'md'
        echohl WarningMsg | echomsg 'DachuBook: 当前文件不是 .md' | echohl None
        return
    endif
    " 不给 profile 时，确保默认配置存在；给了就交给 CLI 报错，
    " **不要**因为名字拼错而自动生成一份空配置。
    if empty(a:profile) && empty(s:EnsureConfig())
        return
    endif
    " CLI 读的是磁盘文件，缓冲区有改动就必须先落盘；没有改动则不写，
    " 免得白触发 BufWritePre 钩子——例如 vim-AutoAdapt 的 Modified 时间戳，
    " 只是重新出一份 PDF 也会把尾部落款日期刷掉。
    if &modified
        silent! write
    endif
    let l:dir = s:OutputDir()
    let l:cmdline = s:BuildArgs(a:profile, a:mode, l:dir)
    let l:which = empty(a:profile) ? '' : '（配置 ' . a:profile . '）'
    echomsg 'DachuBook: ' . a:label . l:which . ' → ' . l:dir . '/'

    " Vim 按系统代码页读子进程输出，UTF-8 会显示成乱码。
    " 让程序改用系统代码页输出（见 src/dachubook/cli.py 的 DACHUBOOK_ANSI）。
    "
    " 注意语法差异：`VAR=1 cmd` 是 POSIX 的写法，cmd.exe 不认，
    " Windows 上要用 `set VAR=1 && cmd`。
    let l:env = has('win32') ? 'set DACHUBOOK_ANSI=1 && ' : 'DACHUBOOK_ANSI=1 '

    " AsyncRun 可用就用它：不阻塞编辑器
    "
    " **不要加 `-cwd=`**：AsyncRun 解析选项时只取到第一个空格
    " （`s:ExtractOpt` 用 `\S`），带空格的目录会从空格处截断，剩下的半截
    " 文件名被当成命令执行——Windows 上就是「文件名、目录名或卷标语法不正确。」。
    " 这里传给 CLI 的 `--entry` / `--output-dir` 都是绝对路径，工作目录不
    " 影响结果，本来也不需要它。
    if exists(':AsyncRun')
        execute 'AsyncRun -mode=async ' . l:env . l:cmdline
    else
        call system(l:env . l:cmdline)
        if v:shell_error == 0
            echomsg 'DachuBook: 完成 → ' . l:dir . '/'
        else
            echohl ErrorMsg | echomsg 'DachuBook: 失败，见 :messages' | echohl None
        endif
    endif
endfunction

" 对外接口 -------------------------------------------------------------{{{1
" 参数可选：配置名（配置目录里的文件）或配置路径。
function! dachubook#page(...) abort
    call s:Run('page', '单页', a:0 ? a:1 : '')
endfunction

function! dachubook#tree(...) abort
    call s:Run('tree', '目录树', a:0 ? a:1 : '')
endfunction

" 命令补全：配置目录里的 profile 名 + 文件路径 -----------------------{{{1
" 默认的 config 不在候选里：留空就是它。
function! dachubook#complete(ArgLead, CmdLine, CursorPos) abort
    let l:matches = []
    let l:dir = s:ConfigDir()
    if !empty(l:dir)
        for l:path in glob(l:dir . '/*.yaml', 0, 1)
            let l:name = fnamemodify(l:path, ':t:r')
            if l:name !=# 'config' && stridx(l:name, a:ArgLead) == 0
                call add(l:matches, l:name)
            endif
        endfor
    endif
    return l:matches + getcompletion(a:ArgLead, 'file')
endfunction

" vim: foldmethod=marker
