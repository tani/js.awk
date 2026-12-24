BEGIN {
    Manifest=ENVIRON["JS262_MANIFEST"]
    Result=ENVIRON["JS262_RESULT"]
    Events=ENVIRON["JS262_EVENTS"]
    Goal="script"
    if (Manifest!="") {
        if (!Result || !Events || ARGC!=1) fatal("invalid Test262 configuration")
    } else {
        if (ARGC>2 || Result!="" || Events!="") fatal("usage: awk -f js.awk [file.js]")
        if (ENVIRON["JS_AWK_HOST"]!="" && ENVIRON["JS_AWK_HOST"]!="none") fatal("unsupported host profile")
        Entry=ARGV[1]
    }
    io_init()
    if (Manifest!="") manifest_read()
    SP=FP=0
    init_values()
    Realm[0]=R=js_realm(0)
    if (FAULT || EX) fatal("realm initialization: " FAULT)
    for (pidx=1;pidx<=PreloadCount;pidx++) execute_file(Preload[pidx],"script",0,1)
    execute_file(Entry,Goal,StrictPrefix,0)
    finish(0,"OK")
}
function manifest_read(   rec,fields,n) {
    while ((getline rec < Manifest)>0) {
        if (split(rec,fields,"\t")!=2) fatal("malformed manifest")
        if (fields[1]=="ENTRY") Entry=unhex(fields[2])
        else if (fields[1]=="GOAL") Goal=fields[2]
        else if (fields[1]=="STRICT") StrictPrefix=fields[2]+0
        else if (fields[1]=="PRELOAD") Preload[++PreloadCount]=unhex(fields[2])
        else fatal("unknown manifest field")
    }
    close(Manifest)
    if (!Entry || (Goal!="script" && Goal!="module")) fatal("missing entry or invalid parse goal")
}
function execute_file(path,goal,prefix,preload,   source,u,result) {
    CurrentFile=path=="" ? "<stdin>" : path
    source=read_bytes(path)
    if (host_error!="") fatal(CurrentFile ": " host_error)
    if (prefix) source="\"use strict\";\n" source
    ERRLINE=1
    u=js_parse(source,goal,R)
    check_error("parse",preload)
    if (!u) fatal("missing parse result")
    UnitFile[u]=path
    if (goal=="module") {
        js_link(u,R)
        check_error("resolution",preload)
    }
    result=js_run(u,R)
    if (HasTLA[u]) ModuleEvalP[u]=result
    if (!EX && !FAULT && !preload) {
        gc_job_end()
        drain_jobs()
        if (ModuleEvalP[u] && !EX && !FAULT) {
            if (PromiseState[result]=="rejected") EX=PromiseResult[result]
            else if (PromiseState[result]!="fulfilled") fatal(CurrentFile ": pending module evaluation")
        }
    }
    check_error("runtime",preload)
}
function check_error(phase,preload,    v,name,msg,diag) {
    if (!EX && !FAULT) return
    diag=CurrentFile ":" ERRLINE ": " phase ": "
    if (FAULT) fatal(diag FAULT)
    v=EX; EX=0
    if (v!=U && v!=NIL) {
        name=get(v,str("constructor"))
        if (isobj(name)) name=get(name,str("name"))
    }
    if (T[name]!="string") name=str("")
    if (isobj(v)) msg=get(v,str("message"))
    else msg=tostr(v)
    diag=diag text(name) (T[msg]=="string" ? ": " text(msg) : "")
    if (preload || FAULT || EX) fatal((preload?"preload: ":"") diag)
    print diag > "/dev/stderr"
    finish(1,"THROW\t" phase "\t" str_hex(name))
}
function unsupported(msg) {
    if (!FAULT) FAULT="unsupported: " msg
    return U
}
function fatal(msg) {
    gsub(/[\r\n\t]/," ",msg)
    print msg > "/dev/stderr"
    finish(2,"ERROR\t" msg)
}
function finish(code,record) {
    if (FIFO!="") {
        close(FIFO)
        if (close(HostCmd)!=0) { code=2; record="ERROR\thost failed" }
    }
    if (Events!="") close(Events)
    if (Result!="") { print record > Result; close(Result) }
    exit code
}
