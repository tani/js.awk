# statement.awk -- statement compiler.  Entry points:
#   cp_statements(list)  compile the K children of `list` (fn top, block, case body)
#   cp_stmt(n)           compile one statement node
#
# Control stack (CpCn entries, CpCk kind): break/continue/return unwind it, emitting
# the cleanup of every construct they leave (UNSCOPE, ENDTRY, iterator close, inlined
# finally, `using` disposal).  There is no break/continue completion record: a jump
# out of a try-finally inlines the finally block (the FINALLY op only resumes normal,
# throw and return records).
#   kinds: scope (UNSCOPE) | try (ENDTRY) | slot (CpCa stack values to DROP)
#          iter (for-of TRY + iterator close, CpCa=async) | fin (try-finally region,
#          CpFn=finally block) | using (disposal wrapper) | loop | switch | label
# Extra ops used beyond parse.awk: USING a=sync|async, DISPOSE, ITERJD a=pc (rec at TOS
# done => jump), ITERMISS a=pc ([rec,res]: missing `return` method => jump).

function cp_cvon() { return FKind[CpU]=="script" || FKind[CpU]=="eval" }
function cp_cvundef() { if (cp_cvon()) { emit("PUSH",U); emit("SETCV") } }
function cp_to(pc,t) { A[pc]=t }

function cp_push(kind,operand,labels,bd,   i) {
    i=++CpCn; CpCk[i]=kind; CpCa[i]=operand; CpLb[i]=labels; CpBd[i]=bd
    CpBkN[i]=0; CpCtN[i]=0; CpHid[i]=0
    return i
}
function cp_hasusing(list,   i,s) {
    for (i=1;i<=PS_N[list];i++) {
        s=PS_K[list,i]
        if (PS_T[s]=="var" && (PS_A[s]=="using" || PS_A[s]=="awaitusing")) return 1
    }
    return 0
}
function cp_usopen(   i) {
    i=cp_push("using",0,"",0); CpUx[i]=emit("TRY",0,0)
}
function cp_usclose(   i,x) {
    i=CpCn; x=CpUx[i]; CpCn--
    emit("ENDTRY"); emit("NORMAL"); B[x]=CpEnd+1; emit("DISPOSE"); emit("FINALLY")
}

# Close iterator rec at TOS (hasval: rec sits below a pending return value).
function cp_iterclose(async,hasval,   x,y) {
    if (hasval) emit("SWAP")
    if (!async) { emit("ITERCLOSE"); return }
    x=emit("ITERJD"); emit("ITERCALL",0,"return"); y=emit("ITERMISS")
    emit("AWAIT"); emit("ITERCHK"); cp_to(y,CpEnd+1); emit("DROP")
    cp_to(x,CpEnd+1); emit("DROP")
}
function cp_inlinefin(i,hasval,   f,cv,j,top,slots) {
    f=CpFn[i]; cv=cp_cvon(); top=CpCn
    emit("ENDTRY")
    if (cv) { emit("GETCV"); cp_cvundef() }
    for (j=i;j<=top;j++) CpHid[j]++
    slots=(hasval?1:0)+(cv?1:0)
    if (slots) cp_push("slot",slots)
    cp_stmt(f)
    if (slots) CpCn--
    for (j=i;j<=top;j++) CpHid[j]--
    if (cv) emit("SETCV")
}
function cp_unwind(down,hasval,   i,k,j,top) {
    top=CpCn
    for (i=top;i>down;i--) {
        if (CpHid[i]) continue
        k=CpCk[i]
        if (k=="scope") emit("UNSCOPE")
        else if (k=="try") emit("ENDTRY")
        else if (k=="slot") { for (j=0;j<CpCa[i];j++) { if (hasval) emit("SWAP"); emit("DROP") } }
        else if (k=="iter") { emit("ENDTRY"); cp_iterclose(CpCa[i],hasval) }
        else if (k=="fin") cp_inlinefin(i,hasval)
        else if (k=="using") { emit("ENDTRY"); emit("NORMAL"); emit("DISPOSE"); emit("FINALLY") }
    }
}
function cp_find(label,wantloop,   i) {
    for (i=CpCn;i>0;i--) {
        if (CpHid[i]) continue
        if (label=="") {
            if (CpCk[i]=="loop" || (!wantloop && CpCk[i]=="switch")) return i
        } else if (index(CpLb[i],"|" label "|") && (!wantloop || CpCk[i]=="loop")) return i
    }
    return 0
}
function cp_endbreaks(i,   k) {
    for (k=1;k<=CpBkN[i];k++) cp_to(CpBk[i,k],CpEnd+1)
}
function cp_endconts(i,t,   k) {
    for (k=1;k<=CpCtN[i];k++) cp_to(CpCt[i,k],t)
}

function cp_statements(list,   i,u) {
    u=cp_hasusing(list)
    if (u) cp_usopen()
    for (i=1;i<=PS_N[list] && !FAULT;i++) cp_stmt(PS_K[list,i])
    if (u) cp_usclose()
}
function cp_block(n,   d,sc) {
    d=PS_DL[n]; sc=(d && DL_c[d])
    if (sc) { emit("SCOPE"); cp_scopedecls(d); cp_push("scope") }
    cp_statements(n)
    if (sc) { CpCn--; emit("UNSCOPE") }
}
function cp_stmt(n) { cp_st(n,"") }

function cp_bnames(p,   t,i,q) {
    t=PS_T[p]
    if (t=="id") emit("LET",PS_A[p])
    else if (t=="default") cp_bnames(PS_A[p])
    else if (t=="rest") cp_bnames(PS_A[p])
    else if (t=="arrpat") { for (i=1;i<=PS_N[p];i++) if (PS_T[PS_K[p,i]]!="hole") cp_bnames(PS_K[p,i]) }
    else if (t=="objpat") {
        for (i=1;i<=PS_N[p];i++) { q=PS_K[p,i]; cp_bnames(PS_T[q]=="rest"?PS_A[q]:PS_B[q]) }
    }
}
function cp_var(n,   kind,i,d,pat,init) {
    kind=PS_A[n]
    for (i=1;i<=PS_N[n];i++) {
        d=PS_K[n,i]; pat=PS_A[d]; init=PS_B[d]; CpLine=PS_L[d]
        if (kind=="var") {
            if (!init) continue
            if (PS_T[pat]=="id") {
                emit("NAME",PS_A[pat]); cp_named(init,PS_A[pat]); emit("SET"); emit("DROP")
            } else { cp_expr(init); cp_pattern(pat,0) }
        } else {
            if (init) { if (PS_T[pat]=="id") cp_named(init,PS_A[pat]); else cp_expr(init) }
            else emit("PUSH",U)
            if (kind=="using" || kind=="awaitusing") emit("USING",kind=="using"?"sync":"async")
            cp_pattern(pat,1)
        }
    }
}

function cp_st(n,lab,   t,a,b,c,d,i,x,y,hv,cv) {
    if (FAULT) return
    t=PS_T[n]; a=PS_A[n]; b=PS_B[n]; c=PS_C[n]; d=PS_D[n]; CpLine=PS_L[n]
    if (t!="while" && t!="do" && t!="for" && t!="forin" && t!="forof" && t!="switch" && t!="labeled" && lab!="") {
        i=cp_push("label",0,lab,CpCn)
        cp_st(n,"")
        CpCn--
        cp_endbreaks(i)
        return
    }
    if (t=="expr") {
        if (!cp_cvon() && (cp_assign_stmt(a) || cp_discard(a))) return
        cp_expr(a); if (cp_cvon()) emit("SETCV"); else emit("DROP")
    }
    else if (t=="var") cp_var(n)
    else if (t=="empty" || t=="debugger") { }
    else if (t=="block") cp_block(n)
    else if (t=="if") {
        cp_cvundef(); x=cp_jcond(a,0); cp_stmt(b)
        if (c) { y=emit("JMP"); patch(x); cp_stmt(c); patch(y) } else patch(x)
    } else if (t=="while") {
        cp_cvundef(); i=cp_push("loop",0,lab,CpCn); x=CpEnd+1
        y=cp_jcond(a,0); cp_stmt(b); emit("JMP",x); patch(y)
        cp_endconts(i,x); CpCn--; cp_endbreaks(i)
    } else if (t=="do") {
        cp_cvundef(); i=cp_push("loop",0,lab,CpCn); x=CpEnd+1
        cp_stmt(a); y=CpEnd+1; z=cp_jcond(b,1); cp_to(z,x)
        cp_endconts(i,y); CpCn--; cp_endbreaks(i)
    } else if (t=="for") cp_for(n,lab)
    else if (t=="forin" || t=="forof") cp_forin(n,lab)
    else if (t=="return") {
        if (a) cp_expr(a,0,Strict[CpU] && !Async[CpU] && !Generator[CpU]); else emit("PUSH",U)
        if (a && Async[CpU] && Generator[CpU]) emit("AWAIT")
        cp_unwind(0,1); emit("RET")
    } else if (t=="break") {
        i=cp_find(a,0); cp_unwind(CpBd[i],0); CpBk[i,++CpBkN[i]]=emit("JMP")
    } else if (t=="continue") {
        i=cp_find(a,1); cp_unwind(i,0); CpCt[i,++CpCtN[i]]=emit("JMP")
    } else if (t=="throw") { cp_expr(a); emit("THROW") }
    else if (t=="with") {
        cp_cvundef(); cp_expr(a); emit("WITH"); cp_push("scope"); cp_stmt(b); CpCn--; emit("UNSCOPE")
    } else if (t=="labeled") cp_st(b,lab "|" a "|")
    else if (t=="try") cp_try(n)
    else if (t=="switch") cp_switch(n,lab)
    else if (t=="fn") {
        if (FN_hoist[n]) emit("FCOPY",FN_bind[n]!=""?FN_bind[n]:FN_name[n])
    } else if (t=="class") {
        cp_class(n); emit("INIT",CL_bind[n]!=""?CL_bind[n]:PS_A[n])
    } else if (t=="exportdefault") {
        if (PS_T[a]=="fn" && FN_decl[a]) { }
        else if (PS_T[a]=="class" && CL_decl[a]) { cp_class(a); emit("INIT",CL_bind[a]) }
        else { cp_expr(a); emit("INIT","*default*") }
    } else unsupported("statement " t)
}

function cp_for(n,lab,   d,sc,bd,i,init,us,rn,top,jf,cont,t) {
    bd=CpCn; cp_cvundef(); d=PS_DL[n]; sc=(d && DL_c[d]); init=PS_A[n]
    if (sc) { emit("SCOPE"); cp_scopedecls(d); cp_push("scope") }
    us=(init && PS_T[init]=="var" && (PS_A[init]=="using" || PS_A[init]=="awaitusing"))
    if (us) cp_usopen()
    if (init) { if (PS_T[init]=="var") cp_stmt(init); else { cp_expr(init); emit("DROP") } }
    rn=(sc && PS_clo[n] && !us)
    if (rn) emit("RENEW")
    i=cp_push("loop",0,lab,bd); top=CpEnd+1
    if (PS_B[n]) jf=cp_jcond(PS_B[n],0)
    cp_stmt(PS_D[n]); cont=CpEnd+1
    if (rn) emit("RENEW")
    if (PS_C[n]) { if (!cp_discard(PS_C[n])) { cp_expr(PS_C[n]); emit("DROP") } }
    emit("JMP",top)
    if (PS_B[n]) patch(jf)
    cp_endconts(i,cont); CpCn--
    if (us) cp_usclose()
    if (sc) { CpCn--; emit("UNSCOPE") }
    cp_endbreaks(i)
}

function cp_forin(n,lab,   t,isof,as,bd,d,sc,left,dcl,pat,knd,i,fx,lp,je,us,x,y,z,sk) {
    t=PS_T[n]; isof=(t=="forof"); as=(isof && PS_D[n]); bd=CpCn; cp_cvundef()
    d=PS_DL[n]; sc=(d && DL_c[d]); left=PS_A[n]; us=0
    if (PS_T[left]=="var") {
        dcl=PS_K[left,1]; pat=PS_A[dcl]; knd=PS_A[left]; us=(knd=="using" || knd=="awaitusing")
        if (PS_B[dcl]) { cp_expr(PS_B[dcl]); cp_pattern(pat,0) }
    }
    if (sc) { emit("SCOPE"); cp_scopedecls(d); cp_expr(PS_B[n]); emit("UNSCOPE") }
    else cp_expr(PS_B[n])
    if (isof) { emit("GETITER",as?1:0); fx=emit("TRY",0,0); cp_push("iter",as?1:0) }
    else { emit("FORIN"); cp_push("slot",1) }
    i=cp_push("loop",0,lab,bd); lp=CpEnd+1
    if (isof) {
        if (as) { emit("ITERCALL",0,""); emit("AWAIT"); je=emit("ITERRES") }
        else je=emit("ITERNEXT")
    } else je=emit("FORINNEXT")
    if (sc) { emit("SCOPE"); cp_scopedecls(d); cp_push("scope") }
    if (PS_T[left]=="var") {
        if (us) emit("USING",knd=="using"?"sync":"async")
        cp_pattern(pat,knd!="var")
    } else cp_pattern(left,0)
    if (us) cp_usopen()
    cp_stmt(PS_C[n])
    if (us) cp_usclose()
    if (sc) { CpCn--; emit("UNSCOPE") }
    emit("JMP",lp)
    cp_endconts(i,lp); CpCn--
    cp_to(je,CpEnd+1)
    if (isof) {
        emit("ENDTRY"); emit("DROP"); sk=emit("JMP"); B[fx]=CpEnd+1
        if (!as) { emit("ITERFIN"); emit("FINALLY") }
        else {
            emit("SWAP"); x=emit("ITERJD"); y=emit("TRY",0,0)
            emit("ITERCALL",0,"return"); z=emit("ITERMISS"); emit("AWAIT"); cp_to(z,CpEnd+1)
            emit("ENDTRY"); emit("DROP"); z=emit("JMP"); cp_to(y,CpEnd+1); emit("DROP")
            cp_to(x,CpEnd+1); cp_to(z,CpEnd+1); emit("DROP"); emit("FINALLY")
        }
        patch(sk)
    } else emit("DROP")
    CpCn=bd; cp_endbreaks(i)
}

function cp_switch(n,lab,   bd,i,d,sc,us,k,c,j,s,dj,nt,dflt,tests,x) {
    bd=CpCn; cp_cvundef(); cp_expr(PS_A[n])
    i=cp_push("switch",0,lab,bd); cp_push("slot",1)
    d=PS_DL[n]; sc=(d && DL_c[d])
    if (sc) { emit("SCOPE"); cp_scopedecls(d); cp_push("scope") }
    us=0
    for (k=1;k<=PS_N[n] && !us;k++) us=cp_hasusing(PS_K[n,k])
    if (us) cp_usopen()
    nt=0; dflt=0
    for (k=1;k<=PS_N[n];k++) {
        c=PS_K[n,k]
        if (PS_A[c]) {
            emit("DUP"); cp_expr(PS_A[c]); emit("BINARY","==="); tests[k]=emit("JT")
        } else dflt=k
    }
    dj=emit("JMP")
    for (k=1;k<=PS_N[n];k++) {
        c=PS_K[n,k]
        if (PS_A[c]) cp_to(tests[k],CpEnd+1); else cp_to(dj,CpEnd+1)
        for (j=1;j<=PS_N[c] && !FAULT;j++) cp_stmt(PS_K[c,j])
    }
    if (!dflt) cp_to(dj,CpEnd+1)
    if (us) cp_usclose()
    if (sc) { CpCn--; emit("UNSCOPE") }
    emit("DROP")
    CpCn=bd; cp_endbreaks(i)
}

function cp_try(n,   blk,pat,cblk,fin,fx,tx,j,cv,ti,d) {
    blk=PS_A[n]; pat=PS_B[n]; cblk=PS_C[n]; fin=PS_D[n]; cv=cp_cvon()
    cp_cvundef()
    if (fin) { fx=emit("TRY",0,0); ti=cp_push("fin",0); CpFn[ti]=fin }
    if (cblk) { tx=emit("TRY",0,0); cp_push("try") }
    cp_block(blk)
    if (cblk) {
        CpCn--; emit("ENDTRY"); j=emit("JMP"); cp_to(tx,CpEnd+1)
        cp_cvundef()
        d=PS_DL[n]
        if (pat && PS_T[pat]=="id") { emit("CATCH",PS_A[pat]); cp_push("scope") }
        else if (pat) { emit("SCOPE"); cp_bnames(pat); cp_pattern(pat,1); cp_push("scope") }
        else { emit("DROP"); emit("SCOPE"); cp_push("scope") }
        if (pat) { emit("SCOPE"); cp_push("scope") }
        if (d) cp_scopedecls(d)
        cp_statements(cblk)
        if (pat) { CpCn--; emit("UNSCOPE") }
        CpCn--; emit("UNSCOPE"); patch(j)
    }
    if (fin) {
        CpCn--; emit("ENDTRY"); emit("NORMAL"); B[fx]=CpEnd+1
        if (cv) { emit("GETCV"); cp_cvundef() }
        cp_push("slot",1+(cv?1:0))
        cp_stmt(fin)
        CpCn--
        if (cv) emit("SETCV")
        emit("FINALLY")
    }
}
