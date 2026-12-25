# Module records: loading, linking (live bindings, cycles, re-exports), namespaces,
# dynamic import and import.meta.  Parse-time tables are described in src/parse.awk.
#
# Exports for the VM:
#   js_link(u,realm)            load + link the graph of parsed module unit u; 0 + EX on error
#   run_dependencies(u,realm)   evaluate u's requests in order (deferred ones: only async deps)
#   import_meta(u)              import.meta object of module unit u (u = module root unit)
#   dynamic_import(u,spec,opts,phase)  -> promise id (u = referrer unit with UnitFile[u])
#   module_namespace(u)         namespace object; module_namespace_deferred(u) for `import defer`
#   module_touch(f)             deferred namespace getter hook: evaluates ModuleGetterDefer[f];
#                               returns 1, or 0 with EX set
#   module_evaluate_deferred(u) the same for any deferred namespace operation on module u
# Module getters (native "module.get") carry ModuleGetterEnv/ModuleGetterKey and
# ModuleGetterDefer.  Namespace objects have ModuleNS[ns]=module, ModuleNSDeferred[ns]=0|1,
# the sorted export names NSCount[ns]/NSName[ns,i] (raw UTF-8) and are non extensible.

# Module identity is the normalized path, in the referring realm and module type.
function module_path(ref,spec,    n,parts,out,i,j,abs,path) {
    if (substr(spec,1,1)!="/") { sub(/[^\/]*$/,"",ref); spec=ref spec }
    abs=substr(spec,1,1)=="/"
    n=split(spec,parts,"/")
    for (i=1;i<=n;i++) {
        if (parts[i]=="" || parts[i]==".") continue
        if (parts[i]==".." && j && out[j]!="..") { j--; continue }
        if (parts[i]==".." && abs) continue
        out[++j]=parts[i]
    }
    for (i=1;i<=j;i++) path=path (i>1 || abs ? "/" : "") out[i]
    if (path=="" && abs) path="/"
    return path
}
function module_load(ref,spec,type,realm,   path,k,u,s,v,i) {
    path=module_path(ref,spec); k=realm SUBSEP str(path) SUBSEP str(type)
    if (k in ModuleID) return ModuleID[k]
    if (k in ModuleFail) { EX=ModuleFail[k]; return 0 }
    if (path=="") { fail("TypeError","cannot load empty module path"); ModuleFail[k]=EX; return 0 }
    if (type!="" && type!="json" && type!="text" && type!="bytes") {
        fail("SyntaxError","unsupported module type " type); ModuleFail[k]=EX; return 0
    }
    s=read_bytes(path)
    if (host_error!="") { fail("TypeError","cannot load " path ": " host_error); ModuleFail[k]=EX; return 0 }
    if (type=="") u=js_parse(s,"module",realm)
    else {
        if (type=="json") v=lib_parse(str(s))
        else if (type=="text") v=str(s)
        else {
            v=vm_construct(I[realm,"Uint8Array"],I[realm,"Uint8Array"],1,num(length(s)))
            for (i=1;i<=length(s) && !EX && !FAULT;i++) put(v,str(i-1 ""),num(ord[substr(s,i,1)]),1)
            if (!EX && !FAULT) BufIm[TaBuf[v]]=1
        }
        if (!EX && !FAULT) {
            u=js_parse("","module",realm)
            if (u) {
                Exports[u]=1; Exported[u,1]="default"; ELocal[u,1]="*default*"; ESpec[u,1]=""
                Reqs[u]=0; Imports[u]=0; ModuleValue[u]=v
            }
        }
    }
    if (EX && !FAULT) ModuleFail[k]=EX
    if (EX || FAULT || !u) return 0
    UnitFile[u]=path; ModuleID[k]=u
    return u
}

# ---- graph loading ------------------------------------------------------------

function module_dep(u,spec,type) { return ModReqDep[u,str(spec),str(type)] }
function module_graph(u,realm,   i,d,k) {
    if (ModuleEnv[u] || ModSeen[u]==ModGen) return 1
    ModSeen[u]=ModGen; ModList[++ModListN]=u
    k=realm SUBSEP str(module_path("",UnitFile[u])) SUBSEP str("")
    if (!ModuleValue[u] && !(k in ModuleID)) ModuleID[k]=u
    for (i=1;i<=Reqs[u];i++) {
        d=module_load(UnitFile[u],ReqSpec[u,i],ReqType[u,i],realm)
        if (!d) return 0
        if (ReqPhase[u,i]=="source") {
            fail("SyntaxError","source phase import of " ReqSpec[u,i] " is not available"); return 0
        }
        ModReqDep[u,str(ReqSpec[u,i]),str(ReqType[u,i])]=d
        if (!module_graph(d,realm)) return 0
    }
    return 1
}

# ---- export resolution -------------------------------------------------------
# module_resolve(m,name): 0 not found, 1 found (ModRM/ModRB), 2 ambiguous.
# ModRB is the raw binding name in module ModRM, or "*namespace*".

function module_resolve(m,name,   i,st) {
    for (i=1;i<=ModRSN;i++) if (ModRSM[i]==m && ModRSName[i]==name) return 0
    ModRSM[++ModRSN]=m; ModRSName[ModRSN]=name
    st=module_resolve1(m,name)
    ModRSN--
    return st
}
function module_resolve1(m,name,   i,j,dep,st,found,fm,fb,lb) {
    for (i=1;i<=Exports[m];i++) {
        if (EStar[m,i] || Exported[m,i]!=name) continue
        if (ESpec[m,i]!="") {
            dep=module_dep(m,ESpec[m,i],EType[m,i])
            if (ENs[m,i]) { ModRM=dep; ModRB="*namespace*"; return 1 }
            return module_resolve(dep,EImported[m,i])
        }
        lb=ELocal[m,i]
        for (j=1;j<=Imports[m];j++) {
            if (Imported[m,j]=="" || Local[m,j]!=lb) continue
            dep=module_dep(m,Spec[m,j],ImportType[m,j])
            if (ImportStar[m,j]) {
                ModRM=dep
                ModRB=ImportPhase[m,j]=="defer" ? "*deferrednamespace*" : "*namespace*"
                return 1
            }
            return module_resolve(dep,Imported[m,j])
        }
        ModRM=m; ModRB=lb
        return 1
    }
    if (name=="default") return 0
    for (i=1;i<=Exports[m];i++) {
        if (!EStar[m,i]) continue
        dep=module_dep(m,ESpec[m,i],EType[m,i])
        st=module_resolve(dep,name)
        if (st==2) return 2
        if (st==1) {
            if (found && (fm!=ModRM || fb!=ModRB)) return 2
            found=1; fm=ModRM; fb=ModRB
        }
    }
    if (found) { ModRM=fm; ModRB=fb }
    return found
}
function module_names(m,star,   i,dep,k) {
    if (ModStar[m]==ModStarGen) return
    ModStar[m]=ModStarGen
    for (i=1;i<=Exports[m];i++) {
        if (EStar[m,i]) continue
        if (star && Exported[m,i]=="default") continue
        k=str(Exported[m,i])
        if (ModNameMark[k]==ModStarGen) continue
        ModNameMark[k]=ModStarGen; ModNameList[++ModNameN]=Exported[m,i]
    }
    for (i=1;i<=Exports[m];i++)
        if (EStar[m,i]) module_names(module_dep(m,ESpec[m,i],EType[m,i]),1)
}

# ---- linking -----------------------------------------------------------------

function js_link(u,realm,   i,m,n,e,ok) {
    if (ModuleEnv[u]) return u
    ModListN=0; ModGen++; ModRSN=0
    ok=module_graph(u,realm)
    n=ModListN
    for (i=1;i<=n;i++) ModLinking[i]=ModList[i]
    if (ok) {
        for (i=1;i<=n;i++) {
            m=ModLinking[i]
            e=ModuleEnv[m]=new_env(RootEnv[realm]); ModuleState[m]=1; ModuleStatus[m]=1
            instantiate(m,e)
            if (ModuleValue[m]) bind(e,str("*default*"),"const",ModuleValue[m])
        }
        for (i=1;i<=n && ok;i++) ok=module_link_one(ModLinking[i])
    }
    if (!ok) {
        for (i=1;i<=n;i++) { ModuleEnv[ModLinking[i]]=0; ModuleState[ModLinking[i]]=0 }
        return 0
    }
    return u
}
function module_link_one(m,   i,e,dep,k,name,st) {
    e=ModuleEnv[m]; ModRSN=0
    for (i=1;i<=Exports[m];i++) {
        if (EStar[m,i]) continue
        if (module_resolve(m,Exported[m,i])!=1) {
            fail("SyntaxError","unresolvable export " Exported[m,i]); return 0
        }
    }
    for (i=1;i<=Imports[m];i++) {
        name=Imported[m,i]
        if (name=="") continue
        dep=module_dep(m,Spec[m,i],ImportType[m,i]); k=str(Local[m,i])
        if (ImportStar[m,i]) {
            bind(e,k,"const",ImportPhase[m,i]=="defer" ? module_namespace_deferred(dep) : module_namespace(dep))
            continue
        }
        ModRSN=0; st=module_resolve(dep,name)
        if (st==0) { fail("SyntaxError","missing export " name " in " Spec[m,i]); return 0 }
        if (st==2) { fail("SyntaxError","ambiguous export " name " in " Spec[m,i]); return 0 }
        if (ModRB=="*namespace*") bind(e,k,"const",module_namespace(ModRM))
        else if (ModRB=="*deferrednamespace*") bind(e,k,"const",module_namespace_deferred(ModRM))
        else { bind(e,k,"import",0); AliasEnv[e,k]=ModuleEnv[ModRM]; AliasName[e,k]=str(ModRB) }
    }
    return 1
}

# ---- namespaces --------------------------------------------------------------

function module_namespace(u) { return module_ns(u,0) }
function module_namespace_deferred(u) { return module_ns(u,1) }
function module_ns(u,deferred,   ns,i,j,n,k,f,t,names,nm,key,x) {
    if (deferred ? DeferNS[u] : Namespace[u]) return deferred ? DeferNS[u] : Namespace[u]
    ns=obj(NIL,"Module")
    if (deferred) DeferNS[u]=ns; else Namespace[u]=ns
    ModuleNS[ns]=u; ModuleNSDeferred[ns]=deferred
    bind(ModuleEnv[u],str(deferred ? "*deferred*" : "*namespace*"),"const",ns)
    ModStarGen++; ModNameN=0; module_names(u,0)
    n=0
    for (i=1;i<=ModNameN;i++) {
        ModRSN=0
        if (module_resolve(u,ModNameList[i])!=1) continue
        names[++n]=ModNameList[i]; NSB[ns,n]=ModRM; NSR[ns,n]=ModRB
    }
    # sort by UTF-16 code unit order (fixed width lowercase hex)
    for (i=2;i<=n;i++) {
        t=names[i]; x=NSB[ns,i]; key=NSR[ns,i]
        for (j=i-1;j>=1 && str_hex(str(names[j]))>str_hex(str(t));j--) {
            names[j+1]=names[j]; NSB[ns,j+1]=NSB[ns,j]; NSR[ns,j+1]=NSR[ns,j]
        }
        names[j+1]=t; NSB[ns,j+1]=x; NSR[ns,j+1]=key
    }
    NSCount[ns]=n
    for (i=1;i<=n;i++) {
        NSName[ns,i]=names[i]
        k=str(names[i]); f=native("module.get","get " names[i],0)
        if (NSR[ns,i]=="*namespace*") {
            module_ns(NSB[ns,i],0)
            ModuleGetterEnv[f]=ModuleEnv[NSB[ns,i]]; ModuleGetterKey[f]=str("*namespace*")
        } else if (NSR[ns,i]=="*deferrednamespace*") {
            module_namespace_deferred(NSB[ns,i])
            ModuleGetterEnv[f]=ModuleEnv[NSB[ns,i]]; ModuleGetterKey[f]=str("*deferred*")
        } else {
            ModuleGetterEnv[f]=ModuleEnv[NSB[ns,i]]; ModuleGetterKey[f]=str(NSR[ns,i])
        }
        if (deferred) ModuleGetterDefer[f]=u
        # Install the live cell internally, bypassing the namespace's rejection
        # of new properties through [[DefineOwnProperty]].
        ob_ordef(ns,k,0,U,1,f,1,U,"","1","0")
    }
    define(ns,W["toStringTag"],str(deferred ? "Deferred Module" : "Module"),""); FrozenExt[ns]=1
    return ns
}
function module_watch(u, p,   f) {
    if (ModuleWatched[u]) return
    ModuleWatched[u]=1
    f=native("module.done","",1)
    ModuleDoneOf[f]=u
    promise_react(p,f,f,0)
}
function module_scc_evaluated(m,   r) {
    r=ModCycleRoot[m]
    if (r) return ModuleStatus[r]==4
    return ModuleStatus[m]==4
}
function module_ready_sync(m,   i,d) {
    if (ModReadySeen[m]==ModReadyGen) return 1
    ModReadySeen[m]=ModReadyGen
    if (module_scc_evaluated(m)) return 1
    if (ModuleStatus[m]==2 || ModuleStatus[m]==3) return 0
    if (HasTLA[m]) return 0
    for (i=1;i<=Reqs[m];i++) {
        d=module_dep(m,ReqSpec[m,i],ReqType[m,i])
        if (!module_ready_sync(d)) return 0
    }
    return 1
}
function module_touch(f) { return ModuleGetterDefer[f] ? module_evaluate_deferred(ModuleGetterDefer[f]) : 1 }
function module_touch_ns(ns,   u, p) {
    if (!ModuleNSDeferred[ns]) return 1
    u=ModuleNS[ns]
    if (!u) return 1
    if (module_scc_evaluated(u)) {
        if (u in ModuleErr) { EX=ModuleErr[u]; return 0 }
        ModuleNSDeferred[ns]=0; return 1
    }
    ModReadyGen++
    if (!module_ready_sync(u)) { fail("TypeError","cannot synchronously evaluate deferred module"); return 0 }
    module_run(u,R)
    if (EX || FAULT) return 0
    p=ModuleEvalP[u]
    if (p && PromiseState[p]=="rejected") { EX=PromiseResult[p]; return 0 }
    if (!module_scc_evaluated(u)) { fail("TypeError","cannot synchronously evaluate deferred module"); return 0 }
    ModuleNSDeferred[ns]=0
    return 1
}
function module_touch_key(ns, k) {
    if (T[k]=="string" && k!=str("then")) return module_touch_ns(ns)
    return 1
}

# ---- evaluation --------------------------------------------------------------

function module_run(m,realm,   v,root) {
    if (m in ModuleErr) { EX=ModuleErr[m]; return U }
    if (ModuleState[m]>=2) {
        root=ModCycleRoot[m] ? ModCycleRoot[m] : m
        if (root!=m && (root in ModuleErr)) { EX=ModuleErr[root]; return U }
        if (root!=m && ModuleEvalP[root] && PromiseState[ModuleEvalP[root]]=="rejected") {
            EX=PromiseResult[ModuleEvalP[root]]; return U
        }
        if (ModuleEvalP[m] && PromiseState[ModuleEvalP[m]]=="rejected") {
            EX=PromiseResult[ModuleEvalP[m]]; return U
        }
        return ModuleEvalP[m] ? ModuleEvalP[m] : U
    }
    v=js_run(m,realm)
    if (EX) { ModuleErr[m]=EX; ModuleStatus[m]=4 }
    return v
}
function module_gather(m,   i) {
    if (ModAMark[m]==ModAGen) return
    if (ModuleStatus[m]==2 || module_scc_evaluated(m)) return
    ModAMark[m]=ModAGen
    if (HasTLA[m]) { ModAL[++ModALN]=m; return }
    for (i=1;i<=Reqs[m];i++) module_gather(ModReqDep[m,str(ReqSpec[m,i]),str(ReqType[m,i])])
}
function module_run_async(m,realm,   base,i,top,ad,v) {
    ModAGen++; base=top=ModALN; ModDepsN=0
    module_gather(m)
    top=ModALN
    for (i=base+1;i<=top && !EX && !FAULT;i++) {
        ad=ModAL[i]
        v=module_run(ad,realm)
        if (EX || FAULT) break
        if (isobj(v) && Kind[v]=="Promise") ModDeps[++ModDepsN]=v
        else if (ModuleEvalP[ad] && Kind[ModuleEvalP[ad]]=="Promise") ModDeps[++ModDepsN]=ModuleEvalP[ad]
    }
    ModALN=base
}
function module_defer_start(p,ns,   id,i,ok,no) {
    id=++ModDeferN
    ModDeferP[id]=p; ModDeferNS[id]=ns; ModDeferRem[id]=ModDepsN; ModDeferDone[id]=0
    for (i=1;i<=ModDepsN;i++) {
        ok=native("module.defer.ok","",1); no=native("module.defer.no","",1)
        ModDeferOf[ok]=id; ModDeferOf[no]=id
        promise_then(ModDeps[i],ok,no)
    }
}
function module_defer_react(f,x,ok,   id) {
    id=ModDeferOf[f]
    if (ModDeferDone[id]) return U
    if (!ok) {
        ModDeferDone[id]=1
        promise_settle(ModDeferP[id],1,x)
        return U
    }
    if (--ModDeferRem[id] == 0) {
        ModDeferDone[id]=1
        promise_resolve_into(ModDeferP[id],ModDeferNS[id])
    }
    return U
}
# Do not await back-edges into the current DFS. Visit every sibling before
# suspending a parent on the outstanding async evaluation promises.
function module_wait(u,d,p,   v,yes,no) {
    if (!ModOnStack[d] && ModCycleRoot[d]) d=ModCycleRoot[d]
    v=ModuleEvalP[d]
    if (!v || PromiseState[v]=="fulfilled") return p
    if (!p) p=ModuleEvalP[u]=promise_new()
    yes=native("module.ready","",1); no=native("module.failed","",1)
    ModuleParent[yes]=ModuleParent[no]=u
    ModuleWaiting[u]++
    promise_then(v,yes,no)
    return p
}
function run_dependencies(u,realm,   i,d,v,p,abase,atop,ad,j,x) {
    ModDfn[u]=ModLow[u]=++ModDfnNext
    ModOnStack[u]=1; ModStack[++ModStackN]=u
    for (i=1;i<=Reqs[u] && !EX && !FAULT;i++) {
        d=module_dep(u,ReqSpec[u,i],ReqType[u,i])
        if (ReqPhase[u,i]=="defer") {
            ModAGen++; abase=ModALN
            module_gather(d)
            atop=ModALN
            for (j=abase+1;j<=atop && !EX && !FAULT;j++) {
                ad=ModAL[j]
                v=module_run(ad,realm)
                if (EX || FAULT) break
                if (!ModuleVisiting[ad]) p=module_wait(u,ad,p)
            }
            ModALN=abase
            continue
        }
        v=module_run(d,realm)
        if (ModOnStack[d] && ModLow[d]<ModLow[u]) ModLow[u]=ModLow[d]
        if (EX || FAULT || ModuleVisiting[d]) continue
        # Once a component has left the DFS stack, its completion is that
        # of its cycle root, even when this edge names another member.
        p=module_wait(u,d,p)
    }
    if (ModLow[u]==ModDfn[u] || EX || FAULT) {
        do {
            x=ModStack[ModStackN--]; delete ModOnStack[x]
            ModCycleRoot[x]=u
        } while (x!=u && ModStackN)
    }
    return p
}
function module_resume(f,failed,v,   u,p) {
    u=ModuleParent[f]; p=ModuleEvalP[u]
    if (PromiseState[p]!="pending") return U
    if (failed) { ModuleErr[u]=v; ModuleStatus[u]=4; promise_settle(p,1,v); return U }
    if (--ModuleWaiting[u]) return U
    ModuleStatus[u]=2
    v=js_body(u,ModuleEnv[u])
    if (EX) {
        ModuleStatus[u]=4
        v=ModuleErr[u]=EX; EX=0; promise_settle(p,1,v); return U
    }
    if (isobj(v) && Kind[v]=="Promise") ModuleStatus[u]=3
    else ModuleStatus[u]=4
    promise_resolve_into(p,v)
    return U
}
function module_evaluate_deferred(u,   v) {
    if (module_scc_evaluated(u)) {
        if (u in ModuleErr) { EX=ModuleErr[u]; return 0 }
        return 1
    }
    ModReadyGen++
    if (!module_ready_sync(u)) { fail("TypeError","cannot synchronously evaluate deferred module"); return 0 }
    v=module_run(u,R)
    if (EX) return 0
    if (!module_scc_evaluated(u)) { fail("TypeError","cannot synchronously evaluate deferred module"); return 0 }
    return 1
}

# ---- import.meta and import() -------------------------------------------------

function import_meta(u) {
    if (!ModMeta[u]) ModMeta[u]=obj(NIL,"Object")
    return ModMeta[u]
}
function module_reject(p,   e) {
    e=EX; EX=0
    promise_settle(p,1,e)
    return p
}
function dynamic_import(u,specId,optionsId,phaseRaw,   p,spec,type,wi,ks,n,i,k,v,f) {
    p=promise_new()
    spec=tostr(specId)
    if (EX) return module_reject(p)
    if (optionsId && optionsId!=U) {
        if (!isobj(optionsId)) { fail("TypeError","import options must be an object"); return module_reject(p) }
        wi=get(optionsId,str("with"))
        if (EX) return module_reject(p)
        if (wi!=U) {
            if (!isobj(wi)) { fail("TypeError","import attributes must be an object"); return module_reject(p) }
            ks=keys(wi,1,0)
            if (EX) return module_reject(p)
            n=N[get(ks,str("length"))]
            for (i=0;i<n;i++) {
                k=get(ks,str(i ""))
                v=get(wi,k)
                if (EX) return module_reject(p)
                if (T[v]!="string") { fail("TypeError","import attribute values must be strings"); return module_reject(p) }
                if (text(k)!="type") { fail("TypeError","unsupported import attribute " text(k)); return module_reject(p) }
                type=text(v)
            }
        }
    }
    f=native("module.import","",2)
    ImportRef[f]=u; ImportKind[f]=type; ImportStage[f]=phaseRaw
    job_enqueue_call(f,U,2,p,spec)
    return p
}
function module_import(f,p,spec,    u,type,phaseRaw,realm,m,r,ns) {
    u=ImportRef[f]; type=ImportKind[f]; phaseRaw=ImportStage[f]; realm=R
    delete ImportRef[f]; delete ImportKind[f]; delete ImportStage[f]
    if (phaseRaw=="source") { fail("SyntaxError","source phase import is not available"); return module_reject(p) }
    m=module_load(UnitFile[u],text(spec),type,realm)
    if (!m || !js_link(m,realm)) {
        if (FAULT) return p
        return module_reject(p)
    }
    if (phaseRaw=="defer") {
        module_run_async(m,realm)
        if (EX) return module_reject(p)
        ns=module_namespace_deferred(m)
        if (ModDepsN) {
            module_defer_start(p,ns)
            return p
        }
        r=0
    } else {
        r=module_run(m,realm)
        if (EX) return module_reject(p)
        ns=module_namespace(m)
        if (!(isobj(r) && Kind[r]=="Promise")) r=0
    }
    if (r) {
        f=native("module.get","",1)
        ModuleGetterEnv[f]=ModuleEnv[m]; ModuleGetterKey[f]=str(phaseRaw=="defer" ? "*deferred*" : "*namespace*")
        promise_resolve_into(p,promise_then(r,f,0))
    } else promise_resolve_into(p,ns)
    return p
}
