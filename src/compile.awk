# Postfix bytecode. Operands are ids, raw identifier names or absolute PCs.
# Function bodies are emitted out of line, so a closure never falls through
# into its own body. The AST may be discarded as soon as compilation finishes.
function cg_program(root,    first,i) {
    CpStrict=0
    first=CpUnits+1
    cp_unit(root)
    for (i=first;i<=CpUnits && !FAULT && !EX;i++) {
        CpU=i
        cp_body(CpNode[i])
        delete CpNode[i]
    }
    return first
}
function cp_unit(f,    u) {
    if (CpGeneration[f]==PS_sid && CpId[f]) return CpId[f]
    u=++CpUnits; CpNode[u]=f; CpGeneration[f]=PS_sid; CpId[f]=u
    FKind[u]=FN_kind[f]; Strict[u]=FN_strict[f]; Fname[u]=FN_name[f]
    Arrow[u]=(FKind[u]=="arrow"); Async[u]=FN_async[f]; Generator[u]=FN_gen[f]
    Length[u]=FN_len[f]+0; Simple[u]=FN_simple[f]; ParamExprs[u]=FN_pexprs[f]
    SelfBind[u]=FN_selfbind[f]; UsesArgs[u]=FN_usesargs[f]; UsesEval[u]=FN_useseval[f]
    UsesThis[u]=FN_usesthis[f]; DefaultCtor[u]=FN_default[f]
    SrcId[u]=PS_sid; SrcPos[u]=PS_S[f]; SrcLen[u]=PS_E[f]-PS_S[f]
    return u
}
function cp_decl(name,kind,f,    i) {
    i=++Decls[CpU]; Dname[CpU,i]=name; Dkind[CpU,i]=kind
    if (kind=="function") Dunit[CpU,i]=cp_unit(f)
}
function cp_module(f,u,   i) {
    HasTLA[u]=FN_tla[f]
    Imports[u]=MI_n[f]; Exports[u]=ME_n[f]; Reqs[u]=MR_n[f]
    for (i=1;i<=Imports[u];i++) {
        Spec[u,i]=MI_spec[f,i]; ImportType[u,i]=MI_type[f,i]; ImportPhase[u,i]=MI_phase[f,i]
        Imported[u,i]=MI_imported[f,i]; Local[u,i]=MI_local[f,i]; ImportStar[u,i]=MI_star[f,i]
    }
    for (i=1;i<=Exports[u];i++) {
        Exported[u,i]=ME_name[f,i]; ELocal[u,i]=ME_local[f,i]; ESpec[u,i]=ME_spec[f,i]
        EImported[u,i]=ME_imported[f,i]; EType[u,i]=ME_type[f,i]; EStar[u,i]=ME_star[f,i]; ENs[u,i]=ME_ns[f,i]
    }
    for (i=1;i<=Reqs[u];i++) {
        ReqSpec[u,i]=MR_spec[f,i]; ReqType[u,i]=MR_type[f,i]; ReqPhase[u,i]=MR_phase[f,i]
    }
}
function cp_body(f,    u,i,k,j,d,p,n) {
    u=CpU; CpCn=0; CpLine=PS_L[f]; Start[u]=CpEnd+1; d=PS_DL[f]; p=FN_params[f]
    if (FKind[u]=="module") cp_module(f,u)
    for (i=1;i<=FV_n[f];i++) cp_decl(FV_name[f,i],FV_ab[f,i]?"fvar":"var")
    for (i=1;i<=FF_n[f];i++) {
        j=FF_node[f,i]; cp_decl(FN_bind[j]!=""?FN_bind[j]:FN_name[j],"function",j)
    }
    for (i=1;i<=DL_c[d];i++) {
        k=DL_kind[d,i]; cp_decl(DL_name[d,i],k=="class"?"let":k,DL_node[d,i])
    }
    if (Simple[u]) {
        Params[u]=PS_N[p]+0
        for (i=1;i<=Params[u];i++) Param[u,i]=PS_A[PS_K[p,i]]
    } else {
        PNames[u]=FP_n[f]
        for (i=1;i<=PNames[u];i++) PName[u,i]=FP_name[f,i]
        for (i=1;i<=PS_N[p];i++) {
            n=PS_K[p,i]
            if (PS_T[n]=="rest") { emit("REST",i-1); n=PS_A[n] }
            else emit("ARG",i-1)
            cp_pattern(n,1)
        }
    }
    if (ParamExprs[u]) emit("BODYSCOPE")
    if (Generator[u]) emit("GENSTART")
    if (DefaultCtor[u] && FKind[u]=="derived") {
        emit("SUPERCTOR"); emit("ARGS"); emit("SUPERCALLA"); emit("SUPERBIND"); emit("RET")
    } else if (FN_expr[f]) {
        cp_expr(FN_body[f],0,1); emit("RET")
    } else cp_statements(FN_body[f])
    emit("END")
}
function cp_scopedecls(d,    i,k) {
    for (i=1;i<=DL_c[d];i++) {
        k=DL_kind[d,i]; emit(k=="const"?"CONST":"LET",DL_name[d,i])
    }
    for (i=1;i<=DL_c[d];i++) if (DL_kind[d,i]=="function") {
        emit("FUNC",cp_unit(DL_node[d,i])); emit("INIT",DL_name[d,i])
    }
}
function cp_directtarget(n,   e) {
    e=n
    while (PS_T[e]=="paren") e=PS_A[e]
    return PS_T[e]=="id" || PS_T[e]=="member" || PS_T[e]=="call" || PS_T[e]=="chain"
}
function cp_destdirect(n,   e) {
    e=n
    while (PS_T[e]=="paren") e=PS_A[e]
    return PS_T[e]=="id" || PS_T[e]=="member"
}
function cp_pattern(n,init,   t,a,b,i,p,j,x,key,rest,q) {
    t=PS_T[n]; a=PS_A[n]; b=PS_B[n]
    if (t=="default") {
        emit("DUP"); x=emit("JNUND"); emit("POP")
        if (PS_T[a]=="id") cp_named(b,PS_A[a]); else cp_expr(b)
        patch(x); cp_pattern(a,init)
    } else if (t=="arrpat") {
        emit("GETITER",0); x=emit("TRY",0,0)
        for (i=1;i<=PS_N[n];i++) {
            p=PS_K[n,i]
            if (PS_T[p]=="rest") {
                q=PS_A[p]
                if (!init && cp_directtarget(q)) {
                    cp_expr(q,1); emit("ITERREST",1); emit("SET"); emit("POP")
                } else { emit("ITERREST",0); cp_pattern(q,init) }
            } else if (!init && PS_T[p]=="default" && cp_directtarget(PS_A[p])) {
                q=PS_A[p]
                cp_expr(q,1)
                emit("ITERSTEP",1)
                emit("DUP"); j=emit("JNUND"); emit("POP")
                if (PS_T[q]=="id") cp_named(PS_B[p],PS_A[q]); else cp_expr(PS_B[p])
                patch(j)
                emit("SET"); emit("POP")
            } else if (!init && PS_T[p]!="hole" && cp_directtarget(p)) {
                cp_expr(p,1)
                emit("ITERSTEP",1)
                emit("SET"); emit("POP")
            } else {
                emit("ITERSTEP",0)
                if (PS_T[p]=="hole") emit("POP"); else cp_pattern(p,init)
            }
        }
        emit("ENDTRY"); emit("NORMAL"); B[x]=CpEnd+1; emit("ITERFIN"); emit("FINALLY")
    } else if (t=="objpat") {
        emit("RTCHK"); rest=PS_T[PS_K[n,PS_N[n]]]=="rest"
        if (rest) emit("ARRAY")
        for (i=1;i<=PS_N[n];i++) {
            p=PS_K[n,i]
            if (PS_T[p]=="rest") { emit("OBJREST"); cp_pattern(PS_A[p],init); break }
            emit("PICK",rest?1:0)
            if (PS_D[p]) { cp_expr(PS_D[p]); emit("TOKEY") }
            else emit("PUSH",str16(PS_A[p]))
            if (rest) emit("EXCLUDE")
            emit("PROP")
            if (!init && cp_destdirect(PS_B[p])) {
                cp_expr(PS_B[p],1)
                emit("SWAP"); emit("GET"); emit("SET"); emit("POP")
            } else if (!init && PS_T[PS_B[p]]=="default" && cp_destdirect(PS_A[PS_B[p]])) {
                cp_expr(PS_A[PS_B[p]],1)
                emit("SWAP"); emit("GET")
                emit("DUP"); x=emit("JNUND"); emit("POP")
                if (PS_T[PS_A[PS_B[p]]]=="id") cp_named(PS_B[PS_B[p]],PS_A[PS_A[PS_B[p]]])
                else cp_expr(PS_B[PS_B[p]])
                patch(x)
                emit("SET"); emit("POP")
            } else { emit("GET"); cp_pattern(PS_B[p],init) }
        }
        if (!rest) emit("POP")
    } else if (t=="id" && init) emit("INIT",a)
    else { cp_expr(n,1); emit("SWAP"); emit("SET"); emit("POP") }
}
function cp_class(n,    name,u,i,m,p,k,s,j,cs) {
    name=PS_A[n]; u=cp_unit(PS_C[n])
    Fname[u]=name!=""?name:CL_inferred[n]; SrcPos[u]=PS_S[n]; SrcLen[u]=PS_E[n]-PS_S[n]
    emit("SCOPE")
    if (name!="") emit("CONST",name)
    if (PS_B[n]) { cs=CpStrict; CpStrict=1; cp_expr(PS_B[n]); CpStrict=cs }
    emit("CLASS",u,PS_B[n]!=0)
    for (i=1;i<=CL_np[n];i++) emit("PRIVDECL",CL_pn[n,i])
    for (i=1;i<=PS_N[n];i++) {
        m=PS_K[n,i]; p=CM_priv[m]; k=PS_C[m]; s=CM_static[m]
        if (p!="" && k!="field" && k!="accessor") {
            cp_expr(PS_B[m]); emit("PRIVMETH",p,(s?"s":"") substr(k,1,1)); continue
        }
        if (p!="") emit("PRIVKEY",p)
        else if (k=="block") emit("PUSH",U)
        else if (PS_D[m]) { cs=CpStrict; CpStrict=1; cp_expr(PS_D[m]); CpStrict=cs; emit("TOKEY") }
        else emit("PUSH",str16(PS_A[m]))
        if (PS_B[m]) cp_expr(PS_B[m]); else emit("PUSH",U)
        if (k=="accessor" && p=="") emit("AUTODEF",0,s)
        else if (k=="field" || k=="block" || k=="accessor") emit("FIELDDEF",k,s)
        else emit("METHOD",substr(k,1,1),s)
    }
    if (name!="") { emit("PICK",1); emit("INIT",name) }
    emit("STATICINIT"); emit("UNSCOPE")
}
function emit(op,a,b,c,d,e,   pc) {
    pc=++CpEnd; Op[pc]=op; A[pc]=a; B[pc]=b
    X1[pc]=c; X2[pc]=d; X3[pc]=e
    Line[pc]=CpLine; StrictPC[pc]=CpStrict
    return pc
}
function patch(pc) { A[pc]=CpEnd+1 }
function cp_constval(n,   t) {
    t=PS_T[n]
    if (t=="num") return ps_numval(PS_A[n],PS_B[n])
    if (t=="str") return str16(PS_A[n])
    if (t=="true") return TRUE
    if (t=="false") return FALSE
    if (t=="null") return NIL
    return 0
}
function cp_jcond(n,jt,   e,t,op,l,r,c) {
    e=n
    while (PS_T[e]=="paren") e=PS_A[e]
    if (PS_T[e]=="bin") {
        op=PS_A[e]; l=PS_B[e]; r=PS_C[e]
        if (op=="==" || op=="!=" || op=="===" || op=="!==" || op=="<" || op=="<=" || op==">" || op==">=") {
            if (PS_T[l]=="id" && PS_T[r]=="id")
                return emit("CMPVVJ",0,op,PS_A[l],PS_A[r],jt)
            if (PS_T[l]=="id" && (c=cp_constval(r)))
                return emit("CMPVCJ",0,op,PS_A[l],c,jt)
            if ((c=cp_constval(l)) && PS_T[r]=="id")
                return emit("CMPCVJ",0,op,c,PS_A[r],jt)
        }
    }
    cp_expr(n)
    return jt ? emit("JT") : emit("JF")
}
function cp_discard(n,   e) {
    e=n
    while (PS_T[e]=="paren") e=PS_A[e]
    if (PS_T[e]=="update" && PS_T[PS_C[e]]=="id") {
        emit("UPDATEVAR",PS_A[PS_C[e]],(PS_A[e]=="++"?1:0)+(!PS_B[e]?2:0)+4)
        return 1
    }
    return 0
}
function cp_assign_stmt(n,   e,tgt,val,base,idx,iraw,upc,c) {
    e=n
    while (PS_T[e]=="paren") e=PS_A[e]
    if (PS_T[e]!="assign" || PS_A[e]!="=") return 0
    tgt=PS_B[e]; val=PS_C[e]
    if (PS_T[tgt]!="member" || PS_C[tgt]!="computed" || PS_D[tgt]) return 0
    base=PS_A[tgt]
    if (PS_T[base]!="id") return 0
    idx=PS_B[tgt]
    if (PS_T[idx]=="id") { iraw=PS_A[idx]; upc=0 }
    else if (PS_T[idx]=="update" && PS_T[PS_C[idx]]=="id") {
        iraw=PS_A[PS_C[idx]]
        upc=(PS_A[idx]=="++"?1:0)+(!PS_B[idx]?2:0)
    } else return 0
    if (PS_T[val]=="id") {
        emit("SETIVAR",PS_A[base],PS_A[val],iraw,upc,0)
        return 1
    }
    c=cp_constval(val)
    if (c) {
        emit("SETIVAR",PS_A[base],0,iraw,upc,c)
        return 1
    }
    return 0
}
function cp_named(n,name) {
    ps_setname(n,name)
    cp_expr(n)
}
function cp_target(n) {
    cp_expr(n,1)
    while (PS_T[n]=="paren") n=PS_A[n]
    if (PS_T[n]=="call") emit("BADTARGET")
}
function cp_optional() { CpOpt[++CpOptN]=emit("OPT") }
function cp_chain(n,ref,tail,   start,j) {
    start=CpOptN
    cp_expr(n,ref,tail)
    j=emit("JMP")
    while (CpOptN>start) patch(CpOpt[CpOptN--])
    emit("PUSH",U); patch(j)
}
function cp_expr(n,ref,tail,   t,a,b,c,d,i,j,k,q,v,x,y,z) {
    if (FAULT) return
    t=PS_T[n]; a=PS_A[n]; b=PS_B[n]; c=PS_C[n]; d=PS_D[n]; CpLine=PS_L[n]
    if (t=="id") { if (ref) emit("NAME",a); else emit("GETVAR",a) }
    else if (t=="str") emit("PUSH",str16(a))
    else if (t=="num") emit("PUSH",ps_numval(a,b))
    else if (t=="big") emit("PUSH",big_parse(a))
    else if (t=="true") emit("PUSH",TRUE)
    else if (t=="false") emit("PUSH",FALSE)
    else if (t=="null") emit("PUSH",NIL)
    else if (t=="this") emit("THIS")
    else if (t=="newtarget") emit("NEWTARGET")
    else if (t=="re") emit("REGEXP",a,b)
    else if (t=="fn") emit("FUNC",cp_unit(n))
    else if (t=="paren") cp_expr(a,ref,tail)
    else if (t=="class") cp_class(n)
    else if (t=="chain") cp_chain(a,ref,tail)
    else if (t=="seq") {
        for (i=1;i<=PS_N[n];i++) {
            cp_expr(PS_K[n,i],0,tail && i==PS_N[n]); if (i<PS_N[n]) emit("POP")
        }
    } else if (t=="cond") {
        x=cp_jcond(a,0); cp_expr(b,0,tail); y=emit("JMP"); patch(x); cp_expr(c,0,tail); patch(y)
    } else if (t=="logic") {
        cp_expr(b); emit("DUP"); x=emit(a=="&&"?"JF":(a=="||"?"JT":"JNNULL"))
        emit("POP"); cp_expr(c,0,tail); patch(x)
    } else if (t=="bin") {
        # Long left-associated chains need no recursive compiler frames.
        j=CpBinN
        while (PS_T[n]=="bin") { CpBin[++CpBinN]=n; n=PS_B[n] }
        cp_expr(n)
        while (CpBinN>j) {
            n=CpBin[CpBinN--]; cp_expr(PS_C[n])
            CpLine=PS_L[n]; emit("BINARY",PS_A[n])
        }
    } else if (t=="unary") {
        cp_expr(b,a=="typeof" || a=="delete")
        if (a=="typeof" || a=="delete") emit(toupper(a))
        else emit("UNARY",a)
    } else if (t=="update") {
        if (PS_T[c]=="id") emit("UPDATEVAR",PS_A[c],(a=="++"?1:0)+(!b?2:0))
        else { cp_target(c); emit("UPDATE",a=="++"?1:-1,!b) }
    } else if (t=="member") {
        if (PS_T[a]=="super") emit("THIS")
        else cp_expr(a)
        if (d) cp_optional()
        if (c=="dot") emit("PUSH",str16(b))
        else if (c=="priv") emit("PRIVKEY",b)
        else cp_expr(b)
        emit(PS_T[a]=="super"?"SUPERPROP":"PROP")
        if (!ref) emit("GET")
    } else if (t=="privin") { cp_expr(b); emit("PRIVIN",a) }
    else if (t=="assign") {
        if (PS_T[b]~/^(arrpat|objpat)$/) {
            cp_expr(c); emit("DUP"); cp_pattern(b,0); return
        }
        cp_target(b)
        if (a!="=") { emit("DUP"); emit("GET") }
        if (a=="&&=" || a=="||=" || a=="??=") {
            emit("DUP"); x=emit(a=="&&="?"JF":(a=="||="?"JT":"JNNULL")); emit("POP")
        }
        if (PS_T[b]=="id" && (a=="=" || x)) cp_named(c,PS_A[b]); else cp_expr(c)
        if (a!="=" && !x) emit("BINARY",substr(a,1,length(a)-1))
        emit("SET")
        if (x) { y=emit("JMP"); patch(x); emit("SWAP"); emit("DROP"); patch(y) }
    } else if (t=="arr") cp_array(n)
    else if (t=="obj") {
        emit("OBJECT")
        for (i=1;i<=PS_N[n];i++) {
            j=PS_K[n,i]; k=PS_A[j]; v=PS_B[j]; q=PS_C[j]
            if (q=="spread" || q=="proto") { cp_expr(v); emit(q=="spread"?"SPREADOBJ":"PROTO"); continue }
            if (PS_D[j]) { cp_expr(PS_D[j]); emit("TOKEY") }
            else emit("PUSH",str16(k))
            if (q=="method" || q=="get" || q=="set") { cp_expr(v); emit("OMETH",substr(q,1,1)) }
            else {
                if (PS_D[j]) cp_expr(v); else cp_named(v,utf8(k))
                emit("FIELD",0,PS_D[j] && ps_isanonfn(v))
            }
        }
    } else if (t=="call" || t=="new" || t=="supercall") {
        if (t=="supercall") emit("SUPERCTOR")
        else {
            cp_expr(a,1); if (d) cp_optional()
            emit("PRECALL")
        }
        for (i=1;i<=PS_N[n];i++) if (PS_T[PS_K[n,i]]=="spread") break
        z=(i<=PS_N[n]); if (z) cp_array(n)
        else for (i=1;i<=PS_N[n];i++) cp_expr(PS_K[n,i])
        while (PS_T[a]=="paren") a=PS_A[a]
        if (t=="supercall") {
            CpLine=PS_L[n]; emit(z?"SUPERCALLA":"SUPERCALL",PS_N[n],0); emit("SUPERBIND")
        } else {
            q=(!d && t=="call" && PS_T[a]=="id" && PS_A[a]=="eval") + (tail?2:0)
            CpLine=PS_L[n]; emit(toupper(t) (z?"A":""),PS_N[n],q)
        }
    } else if (t=="tpl") {
        emit("PUSH",str16(PS_Q[n,0]))
        for (i=1;i<=PS_N[n];i++) {
            cp_expr(PS_K[n,i]); emit("TOSTR"); emit("BINARY","+")
            emit("PUSH",str16(PS_Q[n,i])); emit("BINARY","+")
        }
    } else if (t=="ttpl") {
        cp_expr(a,1); emit("PRECALL"); j=++CpTpl; Tpl[j]=PS_N[b]+1
        for (i=0;i<Tpl[j];i++) {
            TplRaw[j,i+1]=str16(PS_QR[b,i]); TplCooked[j,i+1]=PS_QV[b,i]?str16(PS_Q[b,i]):U
        }
        emit("TEMPLATE",j)
        for (i=1;i<=PS_N[b];i++) cp_expr(PS_K[b,i])
        emit("CALL",Tpl[j],tail?2:0)
    } else if (t=="await") { cp_expr(a); emit("AWAIT") }
    else if (t=="yield") {
        if (a) cp_expr(a); else emit("PUSH",U)
        if (b) {
            emit("GETITER",Async[CpU]); emit("PUSH",U)
            x=emit("YIELDSTAR")
            if (Async[CpU]) emit("AWAIT")
            emit("YIELDRES",x)
            emit("DELEGATE",x); patch(x)
        }
        else { if (Async[CpU]) emit("AWAIT"); emit("YIELD") }
    } else if (t=="importmeta") emit("IMPORTMETA")
    else if (t=="import") { cp_expr(a); if (b) cp_expr(b); emit("IMPORT",c,b!=0) }
    else unsupported("expression " t)
}
function cp_array(n,   i,v) {
    emit("ARRAY")
    for (i=1;i<=PS_N[n];i++) {
        v=PS_K[n,i]
        if (PS_T[v]=="hole") emit("HOLE")
        else if (PS_T[v]=="spread") { cp_expr(PS_A[v]); emit("SPREAD") }
        else { cp_expr(v); emit("APPEND") }
    }
}
