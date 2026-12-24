# Module declarations. Record requested modules in source order independently
# of imports: even `import {} from ...` must load its target.
function mp_wellformed(h,   n,i,u,lo) {
    n=length(h)
    for (i=1;i<=n;i+=4) {
        u=v_unit(substr(h,i,4))
        if (u>=55296 && u<56320) {
            if (i+4>n) return 0
            lo=v_unit(substr(h,i+4,4))
            if (lo<56320 || lo>=57344) return 0
            i+=4
        } else if (u>=56320 && u<57344) return 0
    }
    return 1
}
function mp_name(    name) {
    if (PS_t=="str") {
        if (!mp_wellformed(PS_v)) ps_error("lone surrogate in module name",PS_ln)
        name=utf8(PS_v)
        if (PS_oct) ps_error("octal escape in module name",PS_ln)
    } else if (PS_t=="id") name=PS_v
    else { ps_unexpected(); return "" }
    lx_next(); return name
}
function mp_request(phase,   r,i,key,val,seen) {
    r=PS_root
    if (PS_t!="str") { ps_unexpected(); return }
    MpSpec=mp_name(); MpType=""
    if (ps_eatid("with")) {
        ps_expect("{")
        while (!PS_err && !ps_is("}")) {
            key=mp_name(); ps_expect(":")
            if (PS_t!="str") { ps_unexpected(); return }
            val=mp_name()
            if (key in seen) { ps_error("duplicate import attribute",PS_ln); return }
            seen[key]=1
            MpType=key=="type" && val!=""?val:"!invalid"
            if (!ps_eat(",")) break
        }
        ps_expect("}")
    }
    ps_semi()
    for (i=1;i<=MR_n[r];i++) if (MR_spec[r,i]==MpSpec && MR_type[r,i]==MpType && MR_phase[r,i]==phase) return
    i=++MR_n[r]; MR_spec[r,i]=MpSpec; MR_type[r,i]=MpType; MR_phase[r,i]=phase
}
function mp_import(imported,name,star,   r,i) {
    r=PS_root
    if (!ps_chkid(name,0,"bind")) return
    ps_declname(name,"import")
    i=++MI_n[r]; MI_imported[r,i]=imported; MI_local[r,i]=name; MI_star[r,i]=star
}
function mp_binding(    s) {
    if (PS_t!="id") { ps_unexpected(); return "" }
    s=PS_v; lx_next(); return s
}
function ps_import_decl(   r,start,i,phase,named,name,quoted,local) {
    r=PS_root; start=MI_n[r]+1; lx_next()
    if (PS_t!="str") {
        if (ps_isid("source")) {
            lx_save(90); lx_next()
            if (PS_t=="id" && PS_v!="from") { phase="source"; lx_restore(90); lx_next() }
            else if (PS_t=="id" && PS_v=="from") {
                lx_next()
                if (PS_t=="id" && PS_v=="from") { phase="source"; lx_restore(90); lx_next() }
                else lx_restore(90)
            } else lx_restore(90)
        }
        if (ps_isid("defer")) {
            ps_peek()
            if (PK_v=="*") { phase="defer"; lx_next() }
        }
        named=1
        if (PS_t=="id") {
            local=mp_binding(); mp_import("default",local,0)
            named=phase!="source" && ps_eat(",")
        }
        if (named) {
            if (ps_eat("*")) { ps_expectid("as"); mp_import("*",mp_binding(),1) }
            else {
                ps_expect("{")
                while (!PS_err && !ps_is("}")) {
                    quoted=PS_t=="str"; name=mp_name()
                    if (ps_eatid("as")) local=mp_binding()
                    else if (quoted) { ps_unexpected(); break }
                    else local=name
                    mp_import(name,local,0)
                    if (!ps_eat(",")) break
                }
                ps_expect("}")
            }
        }
        ps_expectid("from")
    }
    mp_request(phase)
    for (i=start;i<=MI_n[r];i++) {
        MI_spec[r,i]=MpSpec; MI_type[r,i]=MpType; MI_phase[r,i]=phase
    }
    return ps_node("empty")
}
function mp_export(name,local,spec,imported,type,star,ns,    r,i) {
    r=PS_root
    if (!star) {
        if (MpSeen[str(name)]==PS_sid) { ps_error("duplicate export '" name "'",PS_ln); return }
        MpSeen[str(name)]=PS_sid
    }
    i=++ME_n[r]; ME_name[r,i]=name; ME_local[r,i]=local; ME_spec[r,i]=spec
    ME_imported[r,i]=imported; ME_type[r,i]=type; ME_star[r,i]=star; ME_ns[r,i]=ns
}
function mp_bound(n,    i,t) {
    t=PS_T[n]
    if (t=="id") mp_export(PS_A[n],PS_A[n])
    else if (t=="pprop") mp_bound(PS_B[n])
    else if (t=="decl" || t=="default" || t=="rest") mp_bound(PS_A[n])
    else for (i=1;i<=PS_N[n];i++) mp_bound(PS_K[n,i])
}
function ps_export_decl(   n,i,j,def,pos,async,star,name,local,src,alias,quoted,external) {
    lx_next()
    if (ps_eat("*")) {
        star=!ps_eatid("as"); if (!star) { name=mp_name(); external=1 }
        ps_expectid("from"); mp_request(""); mp_export(name,"",MpSpec,"*",MpType,star,external+0)
        return ps_node("empty")
    }
    if (ps_eat("{")) {
        while (!ps_is("}") && !PS_err) {
            i++; quoted[i]=PS_t=="str"; src[i]=mp_name(); alias[i]=ps_eatid("as")?mp_name():src[i]
            if (!ps_eat(",")) break
        }
        ps_expect("}"); external=ps_eatid("from")
        if (external) mp_request(""); else ps_semi()
        for (j=1;j<=i && !PS_err;j++) {
            if (external) mp_export(alias[j],"",MpSpec,src[j],MpType,0,0)
            else {
                if (quoted[j] || !ps_chkid(src[j],0,"ref")) { ps_error("invalid local export",PS_ln); break }
                mp_export(alias[j],src[j])
            }
        }
        return ps_node("empty")
    }
    def=ps_eatid("default"); pos=PS_s
    if (ps_isid("async")) {
        ps_peek(); async=PK_t=="id" && PK_v=="function" && !PK_nl && !PK_esc
        if (async) lx_next()
    }
    if (ps_isid("function")) { n=ps_function_decl(async,pos,def); local=FN_bind[n] }
    else if (ps_isid("class")) { n=ps_class(1,def); local=CL_bind[n] }
    else if (def) {
        n=ps_assign(); ps_setname(n,"default"); ps_semi()
        local="*default*"; sc_decllex("let",local,0); n=ps_node("exportdefault",n)
    } else if (ps_isid("var") || ps_isid("const") || ps_isid("let")) {
        n=ps_statement(0); mp_bound(n); return n
    } else { ps_unexpected(); return 0 }
    mp_export(def?"default":local,local)
    return n
}
function module_early(r,   i,name) {
    for (i=1;i<=ME_n[r];i++) {
        name=ME_local[r,i]
        if (name!="" && !((SC_cur,name) in SC_lex) && !((SC_cur,name) in SC_var)) {
            ps_error("undeclared export '" name "'",PS_ln); return
        }
    }
}
