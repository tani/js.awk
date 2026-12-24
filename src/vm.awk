function frame_strict() { return StrictNow[FP] ? 1 : 0 }
# Raw property references defer ToPropertyKey until GetValue/PutValue, after
# ToObject checks the base value.
function raw_prepare(r,   k) {
    if (RawReady[r]) return RawKeyId[r]
    if (RawBase[r]==U || RawBase[r]==NIL) {
        fail("TypeError","Cannot read properties of " (RawBase[r]==U?"undefined":"null"))
        return U
    }
    k=tokey(RawKeyVal[r])
    if (EX || FAULT) return U
    RawKeyId[r]=k; RawReady[r]=1
    return k
}
# Environments use interned name IDs. A binding with value 0 is uninitialized.
function env_alloc(parent,   e) {
    e=++EnvCount; Outer[e]=parent
    GcZE[e]=GcZDepth; GcZEG[e]=GcZGen[GcZDepth]
    return e
}
function new_env(parent) { return env_alloc(parent) }
function bind(e,k,kind,v) {
    BindEpoch++
    if (!((e,k) in Binding)) EnvKey[e,++EnvN[e]]=k
    Binding[e,k]=kind; Cell[e,k]=v
    if (EnvGlobal[e] && (kind=="var" || kind=="function")) {
        if (!own(EnvGlobal[e],k)) define(EnvGlobal[e],k,v,"we")
        else if (kind=="function") put(EnvGlobal[e],k,v,0)
        Binding[e,k]="global"; Cell[e,k]=0
    }
}
function renew(e,   n,i,k) {
    n=new_env(Outer[e])
    for (i=1;i<=EnvN[e];i++) {
        k=EnvKey[e,i]; bind(n,k,Binding[e,k],Cell[e,k])
        if (Deletable[e,k]) Deletable[n,k]=1
    }
    return n
}
function delete_binding(e,k,   i,n) {
    delete Binding[e,k]; delete Cell[e,k]; delete Deletable[e,k]
    n=EnvN[e]
    for (i=1;i<=n;i++) if (EnvKey[e,i]==k) {
        EnvKey[e,i]=EnvKey[e,n]; delete EnvKey[e,n]; EnvN[e]=n-1; break
    }
    BindEpoch++
}
function resolve(e,k,   o,blocked) {
    while (e) {
        o=WithObj[e]
        if (o && has(o,k)) {
            blocked=get(o,W["unscopables"])
            if (!isobj(blocked) || !truth(get(blocked,k))) return e
        }
        if ((e,k) in Binding || (EnvGlobal[e] && has(EnvGlobal[e],k))) return e
        e=Outer[e]
    }
    return 0
}
function load_cell(e,k,   t) {
    if (!e) return fail("ReferenceError",text(k) " is not defined")
    if (WithObj[e]) {
        if (!has(WithObj[e],k)) {
            if (frame_strict()) return fail("ReferenceError",text(k) " is not defined")
            return U
        }
        return get(WithObj[e],k)
    }
    t=((e,k) in Binding) ? Binding[e,k] : ""
    if (t=="global" || t=="") {
        if (!EnvGlobal[e]) return fail("ReferenceError",text(k) " is not defined")
        return get(EnvGlobal[e],k)
    }
    if (t=="import") return load_cell(AliasEnv[e,k],AliasName[e,k])
    if (!Cell[e,k]) return fail("ReferenceError","uninitialized " text(k))
    return Cell[e,k]
}
function vm_lex(e,k,   h,t,v) {
    h=e
    while (h) {
        if (WithObj[h] || EnvGlobal[h]) return 0
        t=((h,k) in Binding) ? Binding[h,k] : ""
        if (t != "") {
            v=Cell[h,k]
            return v ? h : 0
        }
        h=Outer[h]
    }
    return 0
}
function vm_lex_pc(pc,slot,e,k,   h,t,v) {
    if (CBase[pc,slot]==e && CEpoch[pc,slot]==BindEpoch) return CLoc[pc,slot]
    h=e
    while (h) {
        if (WithObj[h] || EnvGlobal[h]) return 0
        t=((h,k) in Binding) ? Binding[h,k] : ""
        if (t != "") {
            v=Cell[h,k]
            if (v) { CBase[pc,slot]=e; CEpoch[pc,slot]=BindEpoch; CLoc[pc,slot]=h; return h }
            return 0
        }
        h=Outer[h]
    }
    return 0
}
function vm_lexval(e,raw,   k,t) {
    if (raw in v_su) k=v_su[raw]; else k=str(raw)
    while (e) {
        if (WithObj[e] || EnvGlobal[e]) return 0
        t=((e,k) in Binding) ? Binding[e,k] : ""
        if (t != "") return Cell[e,k]
        e=Outer[e]
    }
    return 0
}
function vm_nameval(a,   k,e,oe,t,v,h) {
    if (a in v_su) k=v_su[a]; else k=str(a)
    e=Env[FP]
    if (!WithObj[e]) {
        v=Cell[e,k]
        if (v!="") { if (v) return v }
        else if (!EnvGlobal[e]) {
            h=Outer[e]
            if (h && !WithObj[h]) { v=Cell[h,k]; if (v!="") { if (v) return v } }
        }
    }
    oe=WithObj[e]
    t=((e,k) in Binding) ? Binding[e,k] : ""
    if (oe || !t) {
        oe=Outer[e]
        if (!WithObj[e] && !EnvGlobal[e] && oe && !WithObj[oe] && ((oe,k) in Binding)) e=oe
        else e=resolve(e,k)
        oe=WithObj[e]
        t=((e,k) in Binding) ? Binding[e,k] : ""
    }
    if (!oe && (t=="param" || t=="let" || t=="const" || t=="var" || t=="function")) {
        v=Cell[e,k]
        if (!v) { fail("ReferenceError","uninitialized " text(k)); return U }
        return v
    }
    return load_cell(e,k)
}
function vm_updateval(a,b,   k,e,oe,t,v,w,h,loc) {
    if (a in v_su) k=v_su[a]; else k=str(a)
    e=Env[FP]; v=""; loc=0
    if (!WithObj[e]) {
        v=Cell[e,k]
        if (v!="") { if (v) loc=e }
        else if (!EnvGlobal[e]) {
            h=Outer[e]
            if (h && !WithObj[h]) { v=Cell[h,k]; if (v!="") { if (v) loc=h } }
        }
    }
    if (loc && v && T[v]=="number") {
        t=Binding[loc,k]
        if (t=="param" || t=="let" || t=="var" || t=="function" || t=="catch") {
            w=num(N[v]+((b%2)?1:-1))
            if (!EX) Cell[loc,k]=w
            return (b>=2)?v:w
        }
    }
    oe=WithObj[e]
    t=((e,k) in Binding) ? Binding[e,k] : ""
    if (oe || !t) {
        oe=Outer[e]
        if (!WithObj[e] && !EnvGlobal[e] && oe && !WithObj[oe] && ((oe,k) in Binding)) e=oe
        else e=resolve(e,k)
        oe=WithObj[e]
        t=((e,k) in Binding) ? Binding[e,k] : ""
    }
    if (!oe && (t=="param" || t=="let" || t=="var" || t=="function")) {
        v=Cell[e,k]
        if (v) {
            if (T[v]=="number") w=num(N[v]+((b%2)?1:-1))
            else {
                if (T[v]!="bigint") v=tonum(v)
                w=binary((b%2)?"+":"-",v,T[v]=="bigint"?big_parse("1"):num(1))
            }
            if (EX) return U
            Cell[e,k]=w
            return (b>=2)?v:w
        }
        v=load_cell(e,k)
        if (EX) return U
        if (T[v]=="number") w=num(N[v]+((b%2)?1:-1))
        else {
            if (T[v]!="bigint") v=tonum(v)
            w=binary((b%2)?"+":"-",v,T[v]=="bigint"?big_parse("1"):num(1))
        }
        if (EX) return U
        store_cell(e,k,w,0,frame_strict())
        if (EX) return U
        return (b>=2)?v:w
    }
    v=load_cell(e,k)
    if (EX) return U
    if (T[v]=="number") w=num(N[v]+((b%2)?1:-1))
    else {
        if (T[v]!="bigint") v=tonum(v)
        w=binary((b%2)?"+":"-",v,T[v]=="bigint"?big_parse("1"):num(1))
    }
    if (EX) return U
    store_cell(e,k,w,0,frame_strict())
    if (EX) return U
    return (b>=2)?v:w
}
function store_cell(e,k,v,init,strict,   t,o) {
    if (!e && strict) return fail("ReferenceError",text(k) " is not defined")
    if (!e) return put(Global[R],k,v,0)
    if (WithObj[e]) {
        o=WithObj[e]
        if (!has(o,k) && strict) return fail("ReferenceError",text(k) " is not defined")
        return put(o,k,v,strict)
    }
    t=((e,k) in Binding) ? Binding[e,k] : ""
    if (t=="global" || t=="") {
        if (!EnvGlobal[e]) {
            if (strict) return fail("ReferenceError",text(k) " is not defined")
            bind(e,k,"var",v)
            return v
        }
        o=EnvGlobal[e]
        if (!has(o,k) && strict) return fail("ReferenceError",text(k) " is not defined")
        return put(o,k,v,strict)
    }
    if (!init) {
        if (t=="import") return fail("TypeError","assignment to import")
        if (!Cell[e,k]) return fail("ReferenceError","uninitialized " text(k))
        if (t=="self" && !strict) return v
        if (t=="const" || t=="self") return fail("TypeError","assignment to constant")
    }
    return Cell[e,k]=v
}
function var_scope(e) {
    while (e && !VarScope[e]) e=Outer[e]
    return e
}
# Validate every global declaration before creating even the first binding.
function eval_global_declarations(u,g,   i,k,t,existing) {
    for (i=1;i<=Decls[u];i++) {
        k=str(Dname[u,i]); t=Dkind[u,i]
        if (t!="var" && t!="function") continue
        existing=((g,k) in Binding ? Binding[g,k] : "")
        if (existing=="let" || existing=="const" || existing=="import")
            return fail("SyntaxError","redeclaration of " text(k))
        if (ob_getown(EnvGlobal[g],k)) {
            if (t=="function" && !index(ObF,"c") && (!index(ObF,"w") || !index(ObF,"e")))
                return fail("TypeError","cannot declare global function " text(k))
        } else if (!ob_isext(EnvGlobal[g])) return fail("TypeError","global object is not extensible")
    }
}
function global_declarations(u,e,   i,k,t,lexical,g,existing) {
    g=EnvGlobal[e]
    for (i=1;i<=Decls[u];i++) {
        k=str(Dname[u,i]); t=Dkind[u,i]
        lexical=(t=="let" || t=="const")
        existing=((e,k) in Binding ? Binding[e,k] : "")
        if (t=="fvar") continue
        if (existing=="let" || existing=="const")
            return fail("SyntaxError","redeclaration of " text(k))
        if (ob_getown(g,k)) {
            if (lexical && !index(ObF,"c")) return fail("SyntaxError","restricted global " text(k))
            if (t=="function" && !index(ObF,"c") && (!index(ObF,"w") || !index(ObF,"e")))
                return fail("TypeError","cannot declare global function " text(k))
        } else if (!lexical && !ob_isext(g)) return fail("TypeError","global object is not extensible")
    }
}
function instantiate(u,e,   i,k,t,v,dest,varenv,isEval,scope,blocked,before) {
    isEval=(FKind[u]=="eval")
    varenv=(isEval && !Strict[u]) ? var_scope(Outer[e]) : e
    VarScope[varenv]=1
    if (EnvGlobal[e]) {
        global_declarations(u,e)
        if (EX) return
    } else if (isEval && EnvGlobal[varenv]) {
        eval_global_declarations(u,varenv)
        if (EX) return
    }
    for (i=1;i<=Decls[u];i++) {
        k=str(Dname[u,i]); t=Dkind[u,i]
        dest=e
        if (t=="var" || t=="function" || t=="fvar") {
            dest=varenv
            if (isEval && dest!=e) {
                blocked=0
                for (scope=Outer[e];scope;scope=Outer[scope]) {
                    if (!WithObj[scope] && (scope,k) in Binding) {
                        if (Binding[scope,k]~/^(let|const|import)$/) { blocked=1; break }
                        if (scope!=dest && Binding[scope,k]!="catch") { blocked=1; break }
                    }
                    if (scope==dest) break
                }
                if (blocked) {
                    if (t=="fvar") continue
                    return fail("SyntaxError","redeclaration of " text(k))
                }
            }
        }
        if (t=="fvar") {
            if ((dest,k) in Binding && Binding[dest,k]~/^(let|const)$/) continue
            t="var"
        }
        before=((dest,k) in Binding)
        if (t=="var" && before) continue
        if (t=="function") v=closure(Dunit[u,i],e)
        else if (t=="var" && ParamExprs[u] && (Outer[e],k) in Binding && (Binding[Outer[e],k]=="param" || Binding[Outer[e],k]=="var")) v=Cell[Outer[e],k]
        else v=t=="var" ? U : 0
        if (EnvGlobal[dest] && t=="function") {
            if (ob_getown(EnvGlobal[dest],k)) {
                if (index(ObF,"c")) define(EnvGlobal[dest],k,v, isEval ? "wec" : "we")
            } else define(EnvGlobal[dest],k,v, isEval ? "wec" : "we")
        } else if (isEval && EnvGlobal[dest] && !own(EnvGlobal[dest],k)) define(EnvGlobal[dest],k,v,"wec")
        bind(dest,k,t,v)
        if (isEval && !EnvGlobal[dest] && !before && (t=="var" || t=="function")) Deletable[dest,k]=1
    }
}
function closure(u,e,   f,p) {
    f=func_obj(Fname[u],(u in Length)?Length[u]:Params[u]); Code[f]=u; Captured[f]=e
    if (Async[u] || Generator[u]) {
        Proto[f]=I[R,(Async[u]?"Async":"") (Generator[u]?"Generator":"") "Function.prototype"]
    }
    if (!Strict[u] && !Generator[u] && !Async[u] && FKind[u]=="function") {
        if (!I[R,"Function.caller"]) I[R,"Function.caller"]=native("Function.caller","get caller",0)
        if (!I[R,"Function.arguments"]) I[R,"Function.arguments"]=native("Function.arguments","get arguments",0)
        accessor(f,str("caller"),I[R,"Function.caller"],U,"")
        accessor(f,str("arguments"),I[R,"Function.arguments"],U,"")
    }
    if (Arrow[u]) { ArrowThis[f]=Receiver[FP]; class_capture(f) }
    else if (Generator[u] || (!Async[u] && FKind[u]!~/^(method|get|set|field|static)$/)) {
        p=obj(I[R,Generator[u]?(Async[u]?"AsyncGenerator.prototype":"Generator.prototype"):"Object.prototype"],"Object")
        if (!Generator[u]) define(p,str("constructor"),f,"wc")
        define(f,str("prototype"),p,"w")
    }
    return f
}
function push(v) { S[++SP]=v; Ref[SP]="" }
function read_slot(i,   r,k) {
    if (Ref[i]=="cached") return S[i]
    if (Ref[i]=="raw") {
        r=S[i]; k=raw_prepare(r)
        if (EX || FAULT) return U
        if (PrivName[k]) return class_priv_get(RawBase[r],k)
        return get(RawBase[r],k)
    }
    if (Ref[i]=="super") {
        k=S[i]
        if (T[k]=="object" || T[k]=="function") {
            k=tokey(k); if (EX) return U
            S[i]=k
        }
        return class_super_get(Base[i],k)
    }
    if (Ref[i]=="prop" && PrivName[S[i]]) return class_priv_get(Base[i],S[i])
    if (Ref[i]=="prop") return get(Base[i],S[i])
    if (Ref[i]=="name") return load_cell(Base[i],S[i])
    return S[i]
}
function pop(   i,v) { i=SP; v=read_slot(i); SP=i-1; return v }
function write_slot(i,v,   strict, r,k) {
    strict=frame_strict()
    if (Ref[i]=="raw") {
        r=S[i]; k=raw_prepare(r)
        if (EX || FAULT) return v
        return put(RawBase[r],k,v,strict)
    }
    if (Ref[i]=="super") {
        k=S[i]
        if (T[k]=="object" || T[k]=="function") {
            k=tokey(k); if (EX) return v
            S[i]=k
        }
        return class_super_put(Base[i],k,v,strict)
    }
    if (Ref[i]=="prop" && PrivName[S[i]]) return class_priv_put(Base[i],S[i],v)
    if (Ref[i]=="prop") return put(Base[i],S[i],v,strict)
    if (Ref[i]=="name") return store_cell(Base[i],S[i],v,0,strict)
    return fail("ReferenceError","invalid assignment target")
}
function arg(base,argc,i) { return i<=argc ? S[base+i] : U }
function frame(u,e,self,nt,base,   f) {
    f=++FP; Unit[f]=u; Env[f]=e; Receiver[f]=self; Target[f]=nt
    EvalFn[f]=EvalNT[f]=0
    ReturnSP[f]=base; PC[f]=Start[u]; Realm[f]=R; Handlers[f]=0; Pending[f]=0
    Completion[f]=U; AsyncResult[f]=0; CurrentFn[f]=0; RunningGen[f]=0; GenDelIter[f]=0
    CallArgc[f]=0; FrameArgsObj[f]=0; StrictNow[f]=Strict[u]?1:0
}
function start_call(fn,self,base,argc,nt,ret,tail,    u,e,i,ob,k,v,oldfn,oldr,oldsp,b,f,olde,z) {
    if (T[fn]!="function") return fail("TypeError","not callable")
    if (nt && !isctor(fn)) return fail("TypeError","not a constructor")
    if (ClsDef[fn] && !nt) {
        oldr=R; R=FnRealm[fn]; class_nocall(fn,nt); R=oldr
        return U
    }
    if (Kind[fn]=="Proxy") {
        ob=array()
        for (i=1;i<=argc;i++) append(ob,S[base+i])
        return nt?proxy_construct(fn,ob,nt):proxy_call(fn,self,ob)
    }
    if (BoundFn[fn]) {
        b=SP
        for (i=1;i<=BoundCount[fn];i++) push(BoundArg[fn,i])
        for (i=1;i<=argc;i++) push(S[base+i])
        v=vm_apply(BoundFn[fn],nt?self:BoundThis[fn],b,SP-b,nt==fn?BoundFn[fn]:nt)
        SP=b; return v
    }
    oldr=R; R=FnRealm[fn]
    if (Native[fn]!="") {
        oldfn=ActiveFn; ActiveFn=fn; oldsp=SP
        z=gc_zone_push(1)
        GcNest++
        v=builtin(Native[fn],self,argc,base,nt)
        GcNest--
        gc_zone_pop(z,v)
        SP=oldsp; ActiveFn=oldfn; R=oldr
        return v
    }
    u=Code[fn]
    if (!u) return unsupported("missing function body")
    if (nt) self=ClsDerived[fn]?0:obj(ordinary_proto(nt,"Object.prototype"),"Object")
    else if (Arrow[u]) self=ArrowThis[fn]
    else if (!Strict[u]) self=(self==U || self==NIL ? Global[R] : box(self))
    ob=0
    e=env_alloc(Captured[fn])
    if (SelfBind[u]) {
        bind(e,str(Fname[u]),"self",fn)
        olde=e; e=env_alloc(olde)
    }
    if (ParamExprs[u]) {
        VarScope[e]=1
        olde=e; e=env_alloc(olde)
    } else VarScope[e]=1
    if (PNames[u] && !Simple[u]) {
        for (i=1;i<=PNames[u];i++) bind(e,str(PName[u,i]),"param",0)
    } else for (i=1;i<=Params[u];i++) {
        k=ParamKey[u,i]
        if (!k) { k=str(Param[u,i]); ParamKey[u,i]=k }
        if (!((e,k) in Binding)) EnvKey[e,++EnvN[e]]=k
        Binding[e,k]="param"
        Cell[e,k]=(i<=argc ? S[base+i] : U)
    }
    if ((UsesArgs[u] || UsesEval[u]) && !Arrow[u] && !((e,str("arguments")) in Binding)) {
        ob=obj(I[R,"Object.prototype"],"Arguments")
        for (i=1;i<=argc;i++) define(ob,str(i-1 ""),S[base+i],"wec")
        define(ob,str("length"),num(argc),"wc")
        if (!Strict[u] && Simple[u]) {
            define(ob,str("callee"),fn,"wc")
            ArgEnv[ob]=e
            for (i=Params[u];i>=1;i--) {
                k=str(Param[u,i])
                if (i<=argc && !Mapped[e,k]) ArgBinding[ob,str(i-1 "")]=k
                Mapped[e,k]=1
            }
        } else {
            v=I[R,"ThrowTypeError"]
            accessor(ob,str("callee"),v,v,"")
        }
        define(ob,W["iterator"],get(I[R,"Array.prototype"],str("values")),"wc")
        bind(e,str("arguments"),"var",ob)
    }
    if (tail && !Generator[u]) { ret=ReturnSP[FP]; FP-- }
    f=++FP; Unit[f]=u; Env[f]=e; Receiver[f]=self; Target[f]=nt
    EvalFn[f]=EvalNT[f]=0
    ReturnSP[f]=ret; PC[f]=Start[u]; Realm[f]=R; Handlers[f]=0; Pending[f]=0
    Completion[f]=U; AsyncResult[f]=0; CurrentFn[f]=fn; RunningGen[f]=0; GenDelIter[f]=0
    FrameArgsObj[f]=ob; StrictNow[f]=Strict[u]?1:0
    if (!Strict[u] && !Generator[u] && !Async[u] && FKind[u]=="function") {
        CallArgc[f]=argc
        for (i=1;i<=argc;i++) CallArg[f,i]=S[base+i]
    } else CallArgc[f]=0
    if (ClsDef[fn]) class_enter(fn,e,self,nt)
    if (Async[u] && !Generator[u]) AsyncResult[f]=promise_new()
    if (!Simple[u] || DefaultCtor[u]) {
        ActualN[e]=argc
        for (i=1;i<=argc;i++) Actual[e,i]=S[base+i]
    }
    if (!ParamExprs[u] && Decls[u]) instantiate(u,e)
    SP=ret
    return 0
}
function invoke(fn,self,argc,a,b,c,d,    base,v) {
    base=SP
    if (argc>0) push(a)
    if (argc>1) push(b)
    if (argc>2) push(c)
    if (argc>3) push(d)
    v=vm_apply(fn,self,base,argc,0); SP=base
    return v
}
function vm_apply(fn,self,base,argc,nt,    depth,v,oldr,oldsp,z) {
    depth=FP; oldr=R; oldsp=SP
    z=gc_zone_push(0)
    GcNest++
    v=start_call(fn,self,base,argc,nt,SP,0)
    if (!v && !FAULT) v=vm_loop(depth)
    GcNest--
    gc_zone_pop(z,v)
    R=oldr; SP=oldsp
    return v
}
function js_run(u,realm,    e,v,oldr) {
    oldr=R; R=realm
    ScriptRoot[SrcId[u]]=u
    if (ModuleEnv[u]) {
        if (ModuleState[u]>=2) { R=oldr; return ModuleEvalP[u]?ModuleEvalP[u]:U }
        ModuleState[u]=2; ModuleStatus[u]=2; e=ModuleEnv[u]
        ModuleVisiting[u]=1
        v=run_dependencies(u,realm)
        delete ModuleVisiting[u]
        if (!EX && !FAULT && !v) v=js_body(u,e)
        if (EX || FAULT) {
            if (EX) ModuleStatus[u]=4
        } else if (isobj(v) && Kind[v]=="Promise") {
            if (!ModuleEvalP[u]) ModuleEvalP[u]=v
            ModuleStatus[u]=3
            module_watch(u,ModuleEvalP[u])
        } else ModuleStatus[u]=4
    } else {
        e=RootEnv[realm]; instantiate(u,e)
        if (!EX && !FAULT) v=js_body(u,e)
    }
    R=oldr
    return v?v:U
}
function js_body(u,e,   depth) {
    depth=FP
    frame(u,e,ModuleEnv[u]?U:Global[R],0,SP)
    if (HasTLA[u]) AsyncResult[FP]=promise_new()
    return vm_loop(depth)
}
function vm_return(v,   p) {
    p=AsyncResult[FP]
    if (p) {
        if (EX) { v=EX; EX=0; promise_settle(p,1,v) }
        else promise_resolve_into(p,v)
        v=p
    } else if (Target[FP] && !EX) {
        R=Realm[FP-1]
        v=class_ctor_result(v)
    }
    SP=ReturnSP[FP--]; R=Realm[FP]
    return v
}
function trap(   h,c,x) {
    while (Handlers[FP]) {
        h=Handlers[FP]--; SP=CatchSP[FP,h]; Env[FP]=CatchEnv[FP,h]
        c=CatchPC[FP,h]; x=FinallyPC[FP,h]
        if (c) { PC[FP]=c; push(EX); EX=0; return 1 }
        if (x) { PC[FP]=x; push(completion("throw",EX)); EX=0; return 1 }
    }
    return 0
}
function completion(kind,value,   rec) {
    rec=alloc("completion"); AbruptKind[rec]=kind; AbruptVal[rec]=value
    return rec
}
function vm_construct(fn,nt,argc,a,b,c,d,    base,v) {
    base=SP
    if (argc>0) push(a)
    if (argc>1) push(b)
    if (argc>2) push(c)
    if (argc>3) push(d)
    v=vm_apply(fn,U,base,argc,nt); SP=base
    return v
}
# Await and yield share a suspended activation, independent of caller stack depth.
function save_activation(p,   i,j,h) {
    SavePC[p]=PC[FP]; SaveUnit[p]=Unit[FP]; SaveEnv[p]=Env[FP]; SaveThis[p]=Receiver[FP]
    SaveFn[p]=CurrentFn[FP]; SavePending[p]=Pending[FP]; SaveH[p]=Handlers[FP]
    for (h=1;h<=Handlers[FP];h++) {
        SaveCatch[p,h]=CatchPC[FP,h]; SaveFinal[p,h]=FinallyPC[FP,h]
        SaveCatchSP[p,h]=CatchSP[FP,h]-ReturnSP[FP]; SaveCatchEnv[p,h]=CatchEnv[FP,h]
    }
    SaveN[p]=SP-ReturnSP[FP]
    for (j=1;j<=SaveN[p];j++) {
        i=ReturnSP[FP]+j
        SaveVal[p,j]=S[i]; SaveRef[p,j]=Ref[i]; SaveBase[p,j]=Base[i]
    }
}
function vm_suspend(v,   p,yes,no,awaited) {
    awaited=promise_resolve(v)
    if (EX || FAULT) {
        delegate_rejected()
        return U
    }
    p=AsyncResult[FP]
    if (RunningGen[FP]) {
        p=RunningGen[FP]; GenState[p]="awaiting"
    } else if (!p) p=promise_new()
    save_activation(p)
    yes=native("resume","",1); no=native("rejectResume","",1)
    ResumeFor[yes]=ResumeFor[no]=p
    promise_then(awaited,yes,no)
    SP=ReturnSP[FP--]; R=Realm[FP]
    return p
}
function restore_activation(p,   j,h) {
    frame(SaveUnit[p],SaveEnv[p],SaveThis[p],0,SP)
    PC[FP]=SavePC[p]; CurrentFn[FP]=SaveFn[p]
    Pending[FP]=SavePending[p]; Handlers[FP]=SaveH[p]
    for (h=1;h<=Handlers[FP];h++) {
        CatchPC[FP,h]=SaveCatch[p,h]; FinallyPC[FP,h]=SaveFinal[p,h]
        CatchSP[FP,h]=SaveCatchSP[p,h]+SP; CatchEnv[FP,h]=SaveCatchEnv[p,h]
    }
    for (j=1;j<=SaveN[p];j++) {
        push(SaveVal[p,j]); Ref[SP]=SaveRef[p,j]; Base[SP]=SaveBase[p,j]
    }
}
function delegate_rejected(   r,g) {
    g=RunningGen[FP]
    if (g && Op[PC[FP]]=="YIELDRES") {
        r=S[SP]
        if (IterSync[r] && !ItPendDone[r] && GenReceived[g]!="return") it_close_quiet(r)
        delete GenReceived[g]
    }
}
function vm_resume(fn,v,rejected,   p,depth) {
    p=ResumeFor[fn]; depth=FP
    restore_activation(p)
    if (GenState[p]=="awaiting") { GenState[p]="running"; RunningGen[FP]=p }
    else AsyncResult[FP]=p
    if (Disposing[Env[FP]]) {
        DisposeRejected[Env[FP]]=rejected
        push(v)
    } else if (rejected) { EX=v; delegate_rejected() }
    else push(v)
    v=vm_loop(depth)
    if (RunningAsync[p] && GenState[p]!="awaiting") {
        if (GenState[p]=="running") GenState[p]="done"
        async_gen_finish(p,gen_result(v,GenState[p]=="done"))
        async_gen_drain(p)
    }
    return U
}
# An injected return bypasses catches, but must execute each enclosing
# finally, iterator close and resource disposal before completing.
function generator_return(v,    h) {
    while (Handlers[FP]) {
        h=Handlers[FP]--
        if (FinallyPC[FP,h]) {
            SP=CatchSP[FP,h]; Env[FP]=CatchEnv[FP,h]
            PC[FP]=FinallyPC[FP,h]; push(completion("return",v))
            return 0
        }
    }
    return vm_return(v)
}
function delegate_call(g,r,v,    action,fn,objid,result) {
    delete GenMissingReturn[g]
    action=GenReceived[g]; objid=IterObj[r]
    if (action=="" || action=="next") fn=IterNext[r]
    else {
        fn=get(objid,str(action))
        if (EX) return U
        if (fn==U || fn==NIL) {
            if (action=="return") {
                if (IterSync[r]) { ItPendDone[r]=1; return v }
                if (Async[SaveUnit[g]]) { GenMissingReturn[g]=1; return v }
                return gen_result(v,1)
            }
            iter_close(r)
            return fail("TypeError","delegated iterator has no throw method")
        }
    }
    result=invoke(fn,objid,1,v)
    if (EX) return U
    if (IterSync[r]) {
        if (!isobj(result)) return fail("TypeError","invalid iterator result")
        ItPendDone[r]=truth(get(result,str("done")))
        if (!EX) result=get(result,str("value"))
    }
    return result
}
function generator_delegate_direct(gOut,r,value,    objid,fn,act,ok,state,depth) {
    if (Async[SaveUnit[gOut]]) return -1
    objid=IterObj[r]
    if (!GenState[objid] || !(objid in SaveUnit) || Async[SaveUnit[objid]]) return -1
    act=GenReceived[gOut]; if (act=="") act="next"
    if (act=="next") fn=IterNext[r]
    else {
        fn=get(objid,str(act))
        if (EX) return 0
    }
    ok=0
    if (act=="next" && Native[fn]=="Generator.next") ok=1
    else if (act=="throw" && Native[fn]=="Generator.throw") ok=1
    else if (act=="return" && Native[fn]=="Generator.return") ok=1
    if (!ok) return -1
    state=GenState[objid]
    if (!state || state=="running" || state=="awaiting") {
        fail("TypeError","invalid generator state"); return 0
    }
    if (state=="start" && act!="next") state=GenState[objid]="done"
    if (state=="done") {
        if (act=="throw") { EX=value; return 0 }
        GenStepVal=gen_result(act=="return"?value:U,1); return 1
    }
    depth=FP
    restore_activation(objid)
    RunningGen[FP]=objid; GenDelIter[FP]=r; GenState[objid]="running"
    if (state!="start" && Op[PC[FP]]=="YIELDSTAR") { GenReceived[objid]=act; push(value) }
    else if (act=="throw") EX=value
    else if (act=="return") {
        GenStepVal=generator_return(value)
        if (FP==depth) { GenState[objid]="done"; GenStepVal=gen_result(GenStepVal,1); return 1 }
    } else if (state!="start") push(value)
    return 0
}
function generator_step(g,action,value,    state,out,depth,v) {
    state=GenState[g]
    if (!state || state=="running") return fail("TypeError","invalid generator state")
    if (state=="start" && action!="next") state=GenState[g]="done"
    if (state=="done") {
        if (action=="throw") { EX=value; return U }
        v=action=="return"?value:U
    } else {
        depth=FP; restore_activation(g); RunningGen[FP]=g; GenState[g]="running"
        if (state!="start" && Op[PC[FP]]=="YIELDSTAR") {
            GenReceived[g]=action; push(value)
        } else if (action=="throw") EX=value
        else if (action=="return") v=generator_return(value)
        else if (state!="start") push(value)
        if (FP>depth) v=vm_loop(depth)
        if (GenState[g]=="running") GenState[g]="done"
    }
    if (GenState[g]=="awaiting") return U
    if (GenRaw[g]) { delete GenRaw[g]; return v }
    return gen_result(v,GenState[g]=="done")
}
function gen_result(v,done,   out) {
    out=obj(I[R,"Object.prototype"],"Object")
    define(out,str("value"),v,"wec"); define(out,str("done"),bool(done),"wec")
    return out
}
function async_gen_request(g,action,value,   p,i) {
    p=promise_new()
    if (!Async[SaveUnit[g]]) {
        promise_settle(p,1,js_error("TypeError",str("invalid async generator receiver")))
        return p
    }
    i=++GenTail[g]; GenPromise[g,i]=p; GenAction[g,i]=action; GenValue[g,i]=value
    if (!RunningAsync[g]) async_gen_drain(g)
    return p
}
function async_gen_finish(g,v,    i,p) {
    i=++GenHead[g]; p=GenPromise[g,i]
    delete GenPromise[g,i]; delete GenAction[g,i]; delete GenValue[g,i]
    if (EX) { v=EX; EX=0; promise_settle(p,1,v) }
    else promise_resolve_into(p,v)
    RunningAsync[g]=0
}
function async_gen_returned(fn,bad,v,   g,i) {
    g=GenReturning[fn]; i=GenHead[g]+1
    GenAction[g,i]=bad?"throw":"returned"; GenValue[g,i]=v
    async_gen_drain(g)
    return U
}
function async_gen_drain(g,   i,v,action,yes,no,p) {
    while (GenHead[g]<GenTail[g] && !FAULT) {
        i=GenHead[g]+1; RunningAsync[g]=1
        action=GenAction[g,i]
        if (action=="return") {
            p=promise_resolve(GenValue[g,i])
            if (!EX) {
                yes=native("gen.returned","",1); no=native("gen.failed","",1)
                GenReturning[yes]=GenReturning[no]=g
                promise_then(p,yes,no)
                return
            }
            GenValue[g,i]=EX; EX=0; action="throw"
        }
        v=generator_step(g,action=="returned"?"return":action,GenValue[g,i])
        if (GenState[g]=="awaiting") return
        async_gen_finish(g,v)
    }
}
function vm_loop(depth,    pc,op,a,b,v,w,i,j,k,t,h,e,fn,self,tail,ret,rr,oe,ki,kb,kk,iv,iv2,be,ie,ve) {
    while (FP>depth && !FAULT) {
        if (NID>GcLimit || GcObjN-GcSurv>=GcTrig || GcEnvN-GcEnvSurv>=GcTrig || GcBufPending>GcBufTrig) gc_checkpoint()
        if (EX) {
            if (trap()) continue
            j=GenDelIter[FP]; i=RunningGen[FP]
            v=vm_return(U)
            if (j) GenState[i]="done"
            if (FP==depth) return v
            if (!EX) push(v)
            continue
        }
        pc=PC[FP]++; op=Op[pc]; a=A[pc]; b=B[pc]; ERRLINE=Line[pc]
        StrictNow[FP]=((Strict[Unit[FP]] || StrictPC[pc]) ? 1 : 0)
        if (op=="PUSH") { SP++; S[SP]=a; Ref[SP]=""; continue }
        else if (op=="CMPVVJ" || op=="CMPVCJ" || op=="CMPCVJ") {
            e=Env[FP]
            if (op=="CMPVVJ" || op=="CMPVCJ") {
                if (X1[pc] in v_su) k=v_su[X1[pc]]; else k=str(X1[pc])
                if (CBase[pc,1]==e && CEpoch[pc,1]==BindEpoch) {
                    h=CLoc[pc,1]
                    v=h ? Cell[h,k] : 0
                } else {
                    h=e; v=0
                    while (h) {
                        if (WithObj[h] || EnvGlobal[h]) break
                        t=((h,k) in Binding) ? Binding[h,k] : ""
                        if (t!="") {
                            v=Cell[h,k]
                            if (v) { CBase[pc,1]=e; CEpoch[pc,1]=BindEpoch; CLoc[pc,1]=h }
                            break
                        }
                        h=Outer[h]
                    }
                }
                if (v) {
                    if (op=="CMPVCJ") w=X2[pc]
                    else {
                        if (X2[pc] in v_su) kb=v_su[X2[pc]]; else kb=str(X2[pc])
                        if (CBase[pc,2]==e && CEpoch[pc,2]==BindEpoch) {
                            h=CLoc[pc,2]
                            w=h ? Cell[h,kb] : 0
                        } else {
                            h=e; w=0
                            while (h) {
                                if (WithObj[h] || EnvGlobal[h]) break
                                t=((h,kb) in Binding) ? Binding[h,kb] : ""
                                if (t!="") {
                                    w=Cell[h,kb]
                                    if (w) { CBase[pc,2]=e; CEpoch[pc,2]=BindEpoch; CLoc[pc,2]=h }
                                    break
                                }
                                h=Outer[h]
                            }
                        }
                    }
                    if (w) {
                        if (T[v]=="number" && T[w]=="number") {
                            if (b=="===") i=(v!=NAN && w!=NAN && N[v]==N[w])
                            else if (b=="!==") i=!(v!=NAN && w!=NAN && N[v]==N[w])
                            else if (b=="<") i=(v!=NAN && w!=NAN && N[v]<N[w])
                            else if (b=="<=") i=(v!=NAN && w!=NAN && N[v]<=N[w])
                            else if (b==">") i=(v!=NAN && w!=NAN && N[v]>N[w])
                            else if (b==">=") i=(v!=NAN && w!=NAN && N[v]>=N[w])
                            else { rr=binary(b,v,w); if (EX) continue; i=truth(rr) }
                        } else { rr=binary(b,v,w); if (EX) continue; i=truth(rr) }
                        if (X3[pc]) { if (i) PC[FP]=a }
                        else if (!i) PC[FP]=a
                        continue
                    }
                }
            } else {
                if (X2[pc] in v_su) kb=v_su[X2[pc]]; else kb=str(X2[pc])
                if (CBase[pc,2]==e && CEpoch[pc,2]==BindEpoch) {
                    h=CLoc[pc,2]
                    w=h ? Cell[h,kb] : 0
                } else {
                    h=e; w=0
                    while (h) {
                        if (WithObj[h] || EnvGlobal[h]) break
                        t=((h,kb) in Binding) ? Binding[h,kb] : ""
                        if (t!="") {
                            w=Cell[h,kb]
                            if (w) { CBase[pc,2]=e; CEpoch[pc,2]=BindEpoch; CLoc[pc,2]=h }
                            break
                        }
                        h=Outer[h]
                    }
                }
                if (w) {
                    v=X1[pc]
                    rr=binary(b,v,w)
                    if (EX) continue
                    if (X3[pc]) { if (truth(rr)) PC[FP]=a }
                    else if (!truth(rr)) PC[FP]=a
                    continue
                }
            }
            if (op=="CMPVVJ" || op=="CMPVCJ") {
                fn=X1[pc]
                if (fn in v_su) k=v_su[fn]; else k=str(fn)
                e=Env[FP]; v=""
                if (!WithObj[e]) {
                    v=Cell[e,k]
                    if (v=="") {
                        if (!EnvGlobal[e]) { h=Outer[e]; if (h && !WithObj[h]) v=Cell[h,k] }
                    }
                }
                if (v=="" || v==0) {
                    oe=WithObj[e]
                    t=((e,k) in Binding) ? Binding[e,k] : ""
                    if (oe || !t) {
                        h=Outer[e]
                        if (!oe && !EnvGlobal[e] && h && !WithObj[h] && ((h,k) in Binding)) e=h
                        else e=resolve(e,k)
                        oe=WithObj[e]
                        t=((e,k) in Binding) ? Binding[e,k] : ""
                    }
                    if (EX) continue
                    if (!oe && (t=="param" || t=="let" || t=="const" || t=="var" || t=="function")) {
                        v=Cell[e,k]
                        if (!v) { fail("ReferenceError","uninitialized " text(k)); continue }
                    } else { v=load_cell(e,k); if (EX) continue }
                }
            }
            if (op=="CMPVCJ") { w=X2[pc] }
            else {
                fn=(op=="CMPVVJ") ? X2[pc] : X2[pc]
                if (fn in v_su) k=v_su[fn]; else k=str(fn)
                e=Env[FP]; w=""
                if (!WithObj[e]) {
                    w=Cell[e,k]
                    if (w=="") {
                        if (!EnvGlobal[e]) { h=Outer[e]; if (h && !WithObj[h]) w=Cell[h,k] }
                    }
                }
                if (w=="" || w==0) {
                    oe=WithObj[e]
                    t=((e,k) in Binding) ? Binding[e,k] : ""
                    if (oe || !t) {
                        h=Outer[e]
                        if (!oe && !EnvGlobal[e] && h && !WithObj[h] && ((h,k) in Binding)) e=h
                        else e=resolve(e,k)
                        oe=WithObj[e]
                        t=((e,k) in Binding) ? Binding[e,k] : ""
                    }
                    if (EX) continue
                    if (!oe && (t=="param" || t=="let" || t=="const" || t=="var" || t=="function")) {
                        w=Cell[e,k]
                        if (!w) { fail("ReferenceError","uninitialized " text(k)); continue }
                    } else { w=load_cell(e,k); if (EX) continue }
                }
                if (op=="CMPCVJ") v=X1[pc]
            }
            if (T[v]=="number" && T[w]=="number") {
                if (b=="===") i=v_numeq(v,w)
                else if (b=="!==") i=!v_numeq(v,w)
                else if (b=="<") i=(v!=NAN && w!=NAN && N[v]<N[w])
                else if (b=="<=") i=(v!=NAN && w!=NAN && N[v]<=N[w])
                else if (b==">") i=(v!=NAN && w!=NAN && N[v]>N[w])
                else if (b==">=") i=(v!=NAN && w!=NAN && N[v]>=N[w])
                else { rr=binary(b,v,w); if (EX) continue; i=truth(rr) }
            } else {
                rr=binary(b,v,w); if (EX) continue; i=truth(rr)
            }
            if (X3[pc]) { if (i) PC[FP]=a }
            else if (!i) PC[FP]=a
            continue
        }
        else if (op=="SETIVAR") {
            e=Env[FP]
            if (!WithObj[e] && !(b && (a==b || X1[pc]==b || a==X1[pc]))) {
                if (a in v_su) ki=v_su[a]; else ki=str(a)
                if (X1[pc] in v_su) kb=v_su[X1[pc]]; else kb=str(X1[pc])
                be=vm_lex_pc(pc,1,e,ki); ie=vm_lex_pc(pc,2,e,kb)
                if (be && ie) {
                    fn=Cell[be,ki]; iv=Cell[ie,kb]
                    if (fn && T[fn]=="object" && Kind[fn]=="Array" && !FrozenExt[fn] &&
                        Proto[fn]==I[R,"Array.prototype"] && Proto[Proto[fn]]==I[R,"Object.prototype"] &&
                        !ObHasIx[Proto[fn]] && !ObHasIx[I[R,"Object.prototype"]] &&
                        iv && T[iv]=="number") {
                        tv=Binding[ie,kb]
                        if (tv=="param" || tv=="let" || tv=="var" || tv=="function" || tv=="catch") {
                            if (X2[pc]) {
                                iv2=N[iv]+((X2[pc]%2)?1:-1)
                                if (iv2==0 || iv2!=iv2 || iv2>v_max || iv2< -v_max) iv2=num(iv2)
                                else if (iv2>=-65536 && iv2<65536 && iv2==int(iv2)) {
                                    h=iv2+65536
                                    if (h in v_numc) iv2=v_numc[h]
                                    else { NID++; T[NID]="number"; N[NID]=iv2; v_numc[h]=NID; iv2=NID }
                                } else { NID++; T[NID]="number"; N[NID]=iv2; iv2=NID }
                                self=(X2[pc]>=2)?iv:iv2
                            } else { iv2=iv; self=iv }
                            if (T[self]=="number" && self!=NZERO) {
                                ix=N[self]
                                if (ix==int(ix) && ix>=0 && ix<4294967295) {
                                    if (b) {
                                        if (b in v_su) kk=v_su[b]; else kk=str(b)
                                        ve=vm_lex_pc(pc,3,e,kk)
                                        if (ve) rr=Cell[ve,kk]; else rr=""
                                    } else rr=X3[pc]
                                    if (!b || rr!="") {
                                        kk=ObIxKey[ix]
                                        if (!kk) kk=ob_ixkey(ix)
                                        if ((fn,kk) in Attr) {
                                            if (!index(Attr[fn,kk],"a") && index(Attr[fn,kk],"w")) {
                                                if (X2[pc]) Cell[ie,kb]=iv2
                                                Prop[fn,kk]=rr
                                                continue
                                            }
                                        } else if (!(ALRO[fn] && ix>=ALen[fn])) {
                                            if (X2[pc]) Cell[ie,kb]=iv2
                                            ObN[fn]++; ObK[fn,ObN[fn]]=kk; ObPos[fn,kk]=ObN[fn]
                                            Attr[fn,kk]="-wec"; Prop[fn,kk]=rr; ObHasIx[fn]=1
                                            if (!ALRO[fn] && ix>=ALen[fn]) ALen[fn]=ix+1
                                            continue
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            fn=vm_nameval(a)
            if (EX) continue
            if (X2[pc]) self=vm_updateval(X1[pc],X2[pc])
            else self=vm_nameval(X1[pc])
            if (EX) continue
            tail=0
            if (T[self]=="object" || T[self]=="function") tail=1
            else if (T[self]!="string" && T[self]!="symbol") {
                self=tokey(self); if (EX) continue
            }
            if (b) rr=vm_nameval(b)
            else rr=X3[pc]
            if (EX) continue
            if (tail) {
                if (fn==U || fn==NIL) { fail("TypeError","Cannot read properties of " (fn==U?"undefined":"null")); continue }
                self=tokey(self); if (EX) continue
            }
            put(fn,self,rr,frame_strict())
            continue
        }
        else if (op=="GETVAR") {
            if (a in v_su) k=v_su[a]; else k=str(a)
            e=Env[FP]
            if (!WithObj[e]) {
                v=Cell[e,k]
                if (v!="") {
                    if (v) { SP++; S[SP]=v; Ref[SP]=""; continue }
                } else if (!EnvGlobal[e]) {
                    h=Outer[e]
                    if (h && !WithObj[h]) {
                        v=Cell[h,k]
                        if (v!="") { if (v) { SP++; S[SP]=v; Ref[SP]=""; continue } }
                    }
                }
            }
            oe=WithObj[e]
            t=((e,k) in Binding) ? Binding[e,k] : ""
            if (oe || !t) {
                oe=Outer[e]
                if (!WithObj[e] && !EnvGlobal[e] && oe && !WithObj[oe] && ((oe,k) in Binding)) e=oe
                else e=resolve(e,k)
                oe=WithObj[e]
                t=((e,k) in Binding) ? Binding[e,k] : ""
            }
            if (!oe && (t=="param" || t=="let" || t=="const" || t=="var" || t=="function")) {
                v=Cell[e,k]
                SP++; Ref[SP]=""
                if (!v) { fail("ReferenceError","uninitialized " text(k)); S[SP]=U }
                else S[SP]=v
            } else { v=load_cell(e,k); SP++; S[SP]=v; Ref[SP]="" }
            continue
        } else if (op=="NAME") {
            if (a in v_su) k=v_su[a]; else k=str(a)
            SP++; S[SP]=k; Ref[SP]="name"; e=Env[FP]
            t=((e,k) in Binding) ? Binding[e,k] : ""
            if (WithObj[e] || !t) {
                oe=Outer[e]
                if (!WithObj[e] && !EnvGlobal[e] && oe && !WithObj[oe] && ((oe,k) in Binding)) e=oe
                else e=resolve(e,k)
            }
            Base[SP]=e
            continue
        }
        if (op=="JMP") { PC[FP]=a; continue }
        if (op=="BINARY") {
            w=pop(); v=pop()
            if (T[v]=="number" && T[w]=="number") {
                if (a=="===") push(bool(v_numeq(v,w)))
                else if (a=="!==") push(bool(!v_numeq(v,w)))
                else if (a=="<") push(bool(v!=NAN && w!=NAN && N[v]<N[w]))
                else if (a=="<=") push(bool(v!=NAN && w!=NAN && N[v]<=N[w]))
                else if (a==">") push(bool(v!=NAN && w!=NAN && N[v]>N[w]))
                else if (a==">=") push(bool(v!=NAN && w!=NAN && N[v]>=N[w]))
                else if (a=="+") push(num(N[v]+N[w]))
                else if (a=="-") push(num(N[v]-N[w]))
                else push(binary(a,v,w))
            } else push(binary(a,v,w))
            continue
        }
        if (op=="UPDATEVAR") {
            if (a in v_su) k=v_su[a]; else k=str(a)
            e=Env[FP]; v=""
            if (!WithObj[e]) {
                v=Cell[e,k]
                if (v=="") {
                    if (!EnvGlobal[e]) { h=Outer[e]; if (h && !WithObj[h]) { v=Cell[h,k]; if (v!="") e=h } }
                }
            }
            if (v!="" && v && T[v]=="number") {
                t=Binding[e,k]
                if (t=="param" || t=="let" || t=="var" || t=="function" || t=="catch") {
                    iv=N[v]+((b%2)?1:-1)
                    if (iv==0 || iv!=iv || iv>v_max || iv< -v_max) w=num(iv)
                    else if (iv>=-65536 && iv<65536 && iv==int(iv)) {
                        h=iv+65536
                        if (h in v_numc) w=v_numc[h]
                        else { NID++; T[NID]="number"; N[NID]=iv; v_numc[h]=NID; w=NID }
                    } else { NID++; T[NID]="number"; N[NID]=iv; w=NID }
                    if (!EX) {
                        Cell[e,k]=w
                        if (b<4) { SP++; S[SP]=(b>=2)?v:w; Ref[SP]="" }
                    }
                    continue
                }
            }
        }
        if (op=="JF") {
            v=pop()
            if (T[v]=="number") { if (v==NAN || N[v]==0) PC[FP]=a }
            else if (!truth(v)) PC[FP]=a
            continue
        }
        if (op=="JT") {
            v=pop()
            if (T[v]=="number") { if (v!=NAN && N[v]!=0) PC[FP]=a }
            else if (truth(v)) PC[FP]=a
            continue
        }
        if (op=="POP") { pop(); continue }
        if (op=="DROP") { SP--; continue }
        if (op=="DUP") {
            i=SP++; S[SP]=S[i]; Ref[SP]=Ref[i]; Base[SP]=Base[i]
            continue
        }
        if (op=="SWAP") {
            i=SP-1; v=S[i]; S[i]=S[SP]; S[SP]=v
            v=Ref[i]; Ref[i]=Ref[SP]; Ref[SP]=v
            v=Base[i]; Base[i]=Base[SP]; Base[SP]=v
            continue
        }
        if (op=="SETCV") { Completion[FP]=pop(); continue }
        if (op=="SCOPE") { Env[FP]=new_env(Env[FP]); continue }
        if (op=="UNSCOPE") { Env[FP]=Outer[Env[FP]]; continue }
        if (op=="RET") {
            v=pop()
            if (EX) continue
            j=GenDelIter[FP]; i=RunningGen[FP]
            v=vm_return(v)
            if (j) { GenState[i]="done"; push(gen_result(v,1)); continue }
            if (FP==depth) return v
            push(v)
            continue
        }
        if (op=="THIS") push(class_this())
        else if (op=="NEWTARGET") push(class_newtarget())
        else if (op=="PROP") {
            k=S[SP]; if (Ref[SP]!="") k=read_slot(SP); SP--
            v=S[SP]; if (Ref[SP]!="") v=read_slot(SP); SP--
            if (T[k]=="object" || T[k]=="function") {
                rr=alloc("rawref"); RawBase[rr]=v; RawKeyVal[rr]=k; RawKeyId[rr]=0; RawReady[rr]=0
                SP++; S[SP]=rr; Ref[SP]="raw"
            }             else {
                if (T[k]!="string" && T[k]!="symbol") {
                    if (!(T[k]=="number" && (Kind[v]=="TypedArray" || T[v]=="string"))) k=tokey(k)
                }
                SP++; S[SP]=k; Ref[SP]="prop"; Base[SP]=v
            }
        } else if (op=="GET") { if (Ref[SP]!="") S[SP]=read_slot(SP); Ref[SP]="" }
        else if (op=="SET") {
            v=S[SP]; if (Ref[SP]!="") v=read_slot(SP); SP--
            write_slot(SP,v); SP--; SP++; S[SP]=v; Ref[SP]=""
        }
        else if (op=="INIT") {
            v=S[SP]; if (Ref[SP]!="") v=read_slot(SP); SP--
            if (a in v_su) k=v_su[a]; else k=str(a)
            e=resolve(Env[FP],k)
            if (!e) bind(Env[FP],k,"let",v)
            else store_cell(e,k,v,1,frame_strict())
        } else if (op=="UPDATEVAR") {
            if (a in v_su) k=v_su[a]; else k=str(a)
            e=Env[FP]; v=""
            if (!WithObj[e]) {
                v=Cell[e,k]
                if (v=="") {
                    if (!EnvGlobal[e]) { h=Outer[e]; if (h && !WithObj[h]) { v=Cell[h,k]; if (v!="") e=h } }
                }
            } else v=""
            if (v!="" && v && T[v]=="number") {
                t=Binding[e,k]
                if (t=="param" || t=="let" || t=="var" || t=="function" || t=="catch") {
                    w=num(N[v]+((b%2)?1:-1))
                    if (!EX) {
                        Cell[e,k]=w
                        if (b<4) { SP++; S[SP]=(b>=2)?v:w; Ref[SP]="" }
                    }
                    continue
                }
            }
            e=Env[FP]; oe=WithObj[e]
            t=((e,k) in Binding) ? Binding[e,k] : ""
            if (oe || !t) {
                oe=Outer[e]
                if (!WithObj[e] && !EnvGlobal[e] && oe && !WithObj[oe] && ((oe,k) in Binding)) e=oe
                else e=resolve(e,k)
                oe=WithObj[e]
                t=((e,k) in Binding) ? Binding[e,k] : ""
            }
            if (!oe && (t=="param" || t=="let" || t=="var" || t=="function")) {
                v=Cell[e,k]
                if (v) {
                    if (T[v]=="number") w=num(N[v]+((b%2)?1:-1))
                    else {
                        if (T[v]!="bigint") v=tonum(v)
                        w=binary((b%2)?"+":"-",v,T[v]=="bigint"?big_parse("1"):num(1))
                    }
                    if (!EX) {
                        Cell[e,k]=w
                        if (b<4) { SP++; S[SP]=(b>=2)?v:w; Ref[SP]="" }
                    }
                } else {
                    v=load_cell(e,k)
                    if (!EX) {
                        if (T[v]=="number") w=num(N[v]+((b%2)?1:-1))
                        else {
                            if (T[v]!="bigint") v=tonum(v)
                            w=binary((b%2)?"+":"-",v,T[v]=="bigint"?big_parse("1"):num(1))
                        }
                        if (!EX) store_cell(e,k,w,0,frame_strict())
                        if (b<4) { SP++; S[SP]=(b>=2)?v:w; Ref[SP]="" }
                    }
                }
            } else {
                v=load_cell(e,k)
                if (!EX) {
                    if (T[v]=="number") w=num(N[v]+((b%2)?1:-1))
                    else {
                        if (T[v]!="bigint") v=tonum(v)
                        w=binary((b%2)?"+":"-",v,T[v]=="bigint"?big_parse("1"):num(1))
                    }
                    if (!EX) store_cell(e,k,w,0,frame_strict())
                    if (b<4) { SP++; S[SP]=(b>=2)?v:w; Ref[SP]="" }
                }
            }
        } else if (op=="UPDATE") {
            v=read_slot(SP)
            if (T[v]=="number") w=num(N[v]+a)
            else {
                if (T[v]!="bigint") v=tonum(v)
                w=binary(a<0?"-":"+",v,T[v]=="bigint"?big_parse("1"):num(1))
            }
            write_slot(SP,w); SP--; push(b?v:w)
        } else if (op=="TYPEOF") {
            if (Ref[SP]=="name" && !Base[SP]) { SP--; push(str("undefined")) }
            else push(unary("typeof",pop()))
        } else if (op=="DELETE") {
            v=1
            if (Ref[SP]=="super") v=class_super_delete()
            else if (Ref[SP]=="raw") {
                rr=S[SP]; k=raw_prepare(rr)
                if (!EX && !FAULT) v=remove(RawBase[rr],k,frame_strict())
                else v=0
            }
            else if (Ref[SP]=="prop") v=remove(Base[SP],S[SP],frame_strict())
            else if (Ref[SP]=="name" && Base[SP]) {
                e=Base[SP]; k=S[SP]
                if (WithObj[e]) v=remove(WithObj[e],k,0)
                else if ((e,k) in Binding && Binding[e,k]!="") {
                    if (Binding[e,k]=="global") {
                        v=EnvGlobal[e] && remove(EnvGlobal[e],k,0)
                        if (v && !own(EnvGlobal[e],k)) delete_binding(e,k)
                    } else if (Deletable[e,k]) { delete_binding(e,k); v=1 }
                    else v=0
                } else v=EnvGlobal[e] && remove(EnvGlobal[e],k,0)
            }
            SP--; push(bool(v))
        } else if (op=="DUP") {
            i=SP++; S[SP]=S[i]; Ref[SP]=Ref[i]; Base[SP]=Base[i]
        } else if (op=="SWAP") {
            i=SP-1; v=S[i]; S[i]=S[SP]; S[SP]=v
            v=Ref[i]; Ref[i]=Ref[SP]; Ref[SP]=v
            v=Base[i]; Base[i]=Base[SP]; Base[SP]=v
        } else if (op=="POP") pop()
        else if (op=="DROP") SP--
        else if (op=="EXCLUDE") append(S[SP-2],S[SP])
        else if (op=="SETCV") Completion[FP]=pop()
        else if (op=="GETCV") push(Completion[FP])
        else if (op=="PICK") {
            i=SP-a; push(S[i]); Base[SP]=Base[i]; Ref[SP]=Ref[i]
        } else if (op=="TOSTR") push(tostr(pop()))
        else if (op=="TOKEY") push(tokey(pop()))
        else if (op=="JNUND") { if (pop()!=U) PC[FP]=a }
        else if (op=="JNNULL") { v=pop(); if (v!=U && v!=NIL) PC[FP]=a }
        else if (op=="OPT" || op=="PRECALL") {
            rr=(Ref[SP]=="raw") ? S[SP] : 0
            v=read_slot(SP)
            if (op=="OPT" && (v==U || v==NIL)) { SP--; PC[FP]=a }
            else {
                if (rr) { Base[SP]=RawBase[rr]; Ref[SP]="prop" }
                if (Ref[SP]=="super") { Base[SP]=class_super_self(Base[SP]); Ref[SP]="prop" }
                if (Ref[SP]=="name" && WithObj[Base[SP]]) {
                    Base[SP]=WithObj[Base[SP]]; Ref[SP]="prop"
                }
                S[SP]=v
                Ref[SP]=(Ref[SP]=="prop" || Ref[SP]=="cached"?"cached":"")
            }
        }
        else if (op=="UNARY") push(unary(a,pop()))
        else if (op=="BINARY") {
            w=pop(); v=pop()
            if (T[v]=="number" && T[w]=="number") {
                if (a=="===") push(bool(v_numeq(v,w)))
                else if (a=="!==") push(bool(!v_numeq(v,w)))
                else if (a=="<") push(bool(v!=NAN && w!=NAN && N[v]<N[w]))
                else if (a=="<=") push(bool(v!=NAN && w!=NAN && N[v]<=N[w]))
                else if (a==">") push(bool(v!=NAN && w!=NAN && N[v]>N[w]))
                else if (a==">=") push(bool(v!=NAN && w!=NAN && N[v]>=N[w]))
                else if (a=="+") push(num(N[v]+N[w]))
                else if (a=="-") push(num(N[v]-N[w]))
                else push(binary(a,v,w))
            } else push(binary(a,v,w))
        }
        else if (op=="JMP") PC[FP]=a
        else if (op=="JF") {
            v=pop()
            if (T[v]=="number") { if (v==NAN || N[v]==0) PC[FP]=a }
            else if (!truth(v)) PC[FP]=a
        }
        else if (op=="JT") {
            v=pop()
            if (T[v]=="number") { if (v!=NAN && N[v]!=0) PC[FP]=a }
            else if (truth(v)) PC[FP]=a
        }
        else if (op=="JNULL") { v=pop(); if (v==U || v==NIL) PC[FP]=a }
        else if (op=="FUNC") push(closure(a,Env[FP]))
        else if (op=="CALL" || op=="NEW" || op=="CALLA" || op=="NEWA") {
            if (op=="CALLA" || op=="NEWA") {
                v=pop(); a=ALen[v]
                for (j=0;j<a;j++) push(get(v,str(j "")))
                op=op=="CALLA"?"CALL":"NEW"
            }
            i=SP-a
            self=(Ref[i]=="prop" || Ref[i]=="cached")?Base[i]:U
            if (Ref[i]=="super") self=class_super_self(Base[i])
            if (Ref[i]=="name" && WithObj[Base[i]]) self=WithObj[Base[i]]
            fn=read_slot(i)
            for (j=i+1;j<=SP;j++) if (Ref[j]!="") { S[j]=read_slot(j); Ref[j]="" }
            if (EX) continue
            if (b%2 && Native[fn]=="eval" && FnRealm[fn]==R) {
                v=direct_eval(arg(i,a,1)); SP=i-1; push(v); continue
            }
            tail=(op=="CALL" && frame_strict() && !Handlers[FP] && !Target[FP] && !AsyncResult[FP] && (b>=2 || Op[pc+1]=="RET"))
            v=start_call(fn,self,i,a,op=="NEW"?fn:0,i-1,tail)
            if (v) { SP=i-1; push(v) }
        } else if (op=="RET" || op=="END") {
            v=(op=="RET"?pop():(CurrentFn[FP]?U:Completion[FP]))
            if (EX) continue
            j=GenDelIter[FP]; i=RunningGen[FP]
            v=vm_return(v)
            if (j) { GenState[i]="done"; push(gen_result(v,1)); continue }
            if (FP==depth) return v
            push(v)
        } else if (op=="THROW") { v=pop(); if (!EX) EX=v }
        else if (op=="TRY") {
            h=++Handlers[FP]; CatchPC[FP,h]=a; FinallyPC[FP,h]=b
            CatchSP[FP,h]=SP; CatchEnv[FP,h]=Env[FP]
        } else if (op=="ENDTRY") Handlers[FP]--
        else if (op=="CATCH") {
            if (a in v_su) k=v_su[a]; else k=str(a)
            v=pop(); Env[FP]=new_env(Env[FP]); bind(Env[FP],k,"catch",v)
        } else if (op=="NORMAL") push(completion("normal",U))
        else if (op=="USING") {
            e=Env[FP]
            if (!Resources[e]) Resources[e]=dispose_new()
            dispose_add(Resources[e],read_slot(SP),a)
        } else if (op=="DISPOSE") {
            e=Env[FP]; i=Resources[e]
            if (!i) continue
            if (Disposing[e]) {
                v=pop(); j=dispose_continue(i,DisposeRejected[e],v)
            } else {
                v=S[SP]; j=dispose_start(i,AbruptKind[v]=="throw",AbruptVal[v])
            }
            if (j) {
                Disposing[e]=1; PC[FP]--
                v=vm_suspend(dispose_awaiting(i))
                if (FP==depth) return v
                push(v)
            } else {
                delete Resources[e]; delete Disposing[e]; delete DisposeRejected[e]
                if (EX) { S[SP]=completion("throw",EX); EX=0 }
            }
        }
        else if (op=="FINALLY") {
            v=pop()
            if (AbruptKind[v]=="throw") EX=AbruptVal[v]
            else if (AbruptKind[v]=="return") {
                v=generator_return(AbruptVal[v])
                if (FP==depth) return v
                if (v) push(v)
            }
        }
        else if (op=="OBJECT") push(obj(I[R,"Object.prototype"],"Object"))
        else if (op=="ARRAY") push(array())
        else if (op=="FIELD") {
            v=pop(); k=tokey(pop())
            if (b) class_setname(v,k,"")
            define(S[SP],k,v,"wec")
        }
        else if (op=="APPEND") { v=pop(); append(S[SP],v) }
        else if (op=="HOLE") {
            k=str("length"); put(S[SP],k,binary("+",get(S[SP],k),num(1)),1)
        } else if (op=="SCOPE") Env[FP]=new_env(Env[FP])
        else if (op=="UNSCOPE") Env[FP]=Outer[Env[FP]]
        else if (op=="REGEXP") push(regex_literal(a,b))
        else if (op=="GENSTART") {
            v=obj(ordinary_proto(CurrentFn[FP],Async[Unit[FP]]?"AsyncGenerator.prototype":"Generator.prototype"),"Generator")
            GenState[v]="start"; save_activation(v); SP=ReturnSP[FP--]; R=Realm[FP]
            if (FP==depth) return v
            push(v)
        } else if (op=="AWAIT") {
            v=vm_suspend(pop())
            if (FP==depth) return v
            push(v)
        } else if (op=="YIELDSTAR") {
            v=pop(); i=RunningGen[FP]; j=S[SP]
            rr=generator_delegate_direct(i,j,v)
            if (rr<0) push(delegate_call(i,j,v))
            else if (rr==1) push(GenStepVal)
        } else if (op=="YIELDRES") {
            w=pop(); j=S[SP]; i=RunningGen[FP]
            if (GenMissingReturn[i]) {
                delete GenMissingReturn[i]; delete GenReceived[i]
                SP--; PC[FP]=A[a]
                v=generator_return(w)
                if (FP==depth) return v
                continue
            }
            if (IterSync[j]) { t=ItPendDone[j]; v=w }
            else {
                if (!isobj(w)) { fail("TypeError","invalid iterator result"); continue }
                t=truth(get(w,str("done")))
                if (EX) continue
                if (t || IterAsync[j]) v=get(w,str("value"))
                else { v=w; GenRaw[i]=1 }
                if (EX) continue
            }
            if (t) {
                SP--; PC[FP]=A[a]
                if (GenReceived[i]=="return") {
                    delete GenReceived[i]
                    v=generator_return(v)
                    if (FP==depth) return v
                    continue
                }
            }
            delete GenReceived[i]; push(v)
        } else if (op=="YIELD" || op=="DELEGATE") {
            v=pop()
            if (op=="DELEGATE") PC[FP]=a
            i=RunningGen[FP]; save_activation(i); GenState[i]="suspended"
            j=GenDelIter[FP]
            SP=ReturnSP[FP--]; R=Realm[FP]
            if (j) {
                if (GenRaw[i]) { delete GenRaw[i]; push(v) }
                else push(gen_result(v,0))
                continue
            }
            return v
        } else vm_extended(op,a,b,pc)
    }
    return U
}

function vm_extended(op,a,b,pc,    e,i,k,v,w) {
        if (op=="ARG" || op=="REST" || op=="ARGS") {
            e=Env[FP]
            if (op=="ARG") push(a<ActualN[e]?Actual[e,a+1]:U)
            else {
                v=array()
                for (i=(op=="REST"?a:0)+1;i<=ActualN[e];i++) append(v,Actual[e,i])
                push(v)
            }
        } else if (op=="BODYSCOPE") {
            Env[FP]=new_env(Env[FP]); instantiate(Unit[FP],Env[FP])
        } else if (op=="LET" || op=="CONST" || op=="VAR") {
            if (a in v_su) k=v_su[a]; else k=str(a)
            e=Env[FP]
            if (op!="VAR" || !((e,k) in Binding)) bind(e,k,tolower(op),op=="VAR"?U:0)
        } else if (op=="RENEW") Env[FP]=renew(Env[FP])
        else if (op=="WITH") { v=box(pop()); Env[FP]=new_env(Env[FP]); WithObj[Env[FP]]=v }
        else if (op=="BADTARGET") fail("ReferenceError","invalid assignment target")
        else if (op=="FCOPY") {
            if (a in v_su) k=v_su[a]; else k=str(a)
            e=var_scope(Env[FP]); v=load_cell(Env[FP],k)
            if (!EX) {
                if (!((e,k) in Binding)) {
                    if (EnvGlobal[e]) {
                        if (own(EnvGlobal[e],k)) put(EnvGlobal[e],k,v,0)
                        else define(EnvGlobal[e],k,v,FKind[Unit[FP]]=="eval"?"wec":"we")
                        bind(e,k,"var",v)
                    } else {
                        bind(e,k,"var",v)
                        if (FKind[Unit[FP]]=="eval" && !Strict[Unit[FP]]) Deletable[e,k]=1
                    }
                } else if (Binding[e,k]!~/^(let|const)$/) store_cell(e,k,v,0,0)
            }
        } else if (op=="RTCHK") {
            v=read_slot(SP); if (v==U || v==NIL) fail("TypeError","cannot destructure null or undefined")
        } else if (op=="IMPORTMETA") push(import_meta(ScriptRoot[SrcId[Unit[FP]]]))
        else if (op=="IMPORT") {
            w=b?pop():U; v=pop(); push(dynamic_import(ScriptRoot[SrcId[Unit[FP]]],v,w,a))
        } else if (op=="ITERJD") { if (IterDone[S[SP]]) PC[FP]=a }
        else if (op=="ITERMISS") { if (ItMissing[S[SP-1]]) PC[FP]=a }
        else if (class_isop(op)) class_op(op,a,b)
        else if (op~/^(GETITER|ITERSTEP|ITERREST|ITERNEXT|ITERCLOSE|ITERFIN|ITERCALL|ITERRES|ITERCHK|FORIN|FORINNEXT|SPREAD|SPREADOBJ|OBJREST|TEMPLATE|PROTO)$/) iter_op(op,a,b)
        else unsupported("instruction " op " at " pc)
}
