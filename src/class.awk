# class.awk -- classes, private names, super, object-literal methods.
#
# Instructions handled by class_op(op,a,b) (see parse.awk header):
#   CLASS PRIVDECL PRIVKEY PRIVIN METHOD PRIVMETH FIELDDEF STATICINIT SUPERCALL
#   SUPERCALLA SUPERPROP OMETH.   Test class_isop(op) in the dispatcher.
#
# State (all prefixed Cls/Priv/Sup so they never collide):
#   ClsDef[f]=1 class constructor, ClsDerived[f], HomeObject[f] (home object of any method)
#   ClsIN[f] ClsIK[f,i] ClsII[f,i]        instance fields (key, initializer closure or U)
#   ClsPN[f] ClsPL[f,i] ClsPF[f,pn,kind]  instance private methods/accessors (kind m g s)
#   ClsSN[f] ClsSK[f,i] ClsSI[f,i] ClsSB[f,i]  static elements (key, closure, block flag)
#   Private names are fresh "symbol" ids (PrivName[pn]=1, Desc[pn]="#x"), never visible
#   to property enumeration.  Private elements live apart from properties:
#   PrivK[o,pn] "f" field | "m" method | "a" accessor, PrivV (value / method), PrivG/PrivS.
#   Name "#x" is bound in the class scope as the environment binding "#x".
#   super.x references are Ref[i]=="super" with Base[i]=holder id (SupThis/SupBase[holder]).
#   Derived constructors keep `this` and new.target uncommitted in env bindings
#   "%this" (Cell 0 until super() returns) and "%nt".
#
# Hooks the VM must call (see class_* below):
#   THIS            push(Receiver[FP]?Receiver[FP]:class_this())
#   NEW_TARGET      push(class_newtarget())
#   read_slot       Ref[i]=="super" -> class_super_get(Base[i],S[i]);
#                   Ref[i]=="prop" && PrivName[S[i]] -> class_priv_get(Base[i],S[i])
#   write_slot      same pair with class_super_put(Base[i],S[i],v,strict) / class_priv_put(Base[i],S[i],v)
#   CALL/NEW self   Ref[i]=="super" ? class_super_self(Base[i]) : (prop ? Base[i] : U)
#   DELETE          Ref[SP]=="super" -> class_super_delete()
#   closure() arrow class_capture(f)  after ArrowThis[f]=Receiver[FP]
#   start_call      after the not-a-constructor check: if (class_nocall(fn,nt)) return U
#                   self for `nt`: FKind[u]=="derived" ? 0 : obj(...)
#                   after frame(): if (ClsDef[fn]) class_enter(fn,e,self,nt)
#                   (do not bind the class's own Fname in a class ctor env; the parser's
#                    inner class binding provides it)
#   vm_return       else if (Target[FP]) v=class_ctor_result(v)
#   direct eval     after frame() of the eval unit: class_evalframe(callerFP)

function class_isop(op) {
    return op ~ /^(CLASS|PRIVDECL|PRIVKEY|PRIVIN|METHOD|PRIVMETH|FIELDDEF|AUTODEF|STATICINIT|SUPERCTOR|SUPERCALL|SUPERCALLA|SUPERBIND|SUPERPROP|OMETH)$/
}

function class_op(op,a,b,    f,p,k,fn,o,u,st,kind) {
    if (op=="CLASS") class_create(a,b+0)
    else if (op=="PRIVDECL") class_privdecl(a)
    else if (op=="PRIVKEY") push(class_privname(a))
    else if (op=="PRIVIN") {
        o=pop(); k=class_privname(a)
        if (EX) return
        if (!isobj(o)) { fail("TypeError","Cannot use 'in' operator to search for '" text(Desc[k]) "' in a non-object"); return }
        push(bool((o,k) in PrivK))
    } else if (op=="METHOD") {
        fn=pop(); k=pop()
        class_defmethod(b+0?S[SP-1]:S[SP],k,fn,a,"0")
    } else if (op=="OMETH") {
        fn=pop(); k=pop()
        class_defmethod(S[SP],k,fn,a,"1")
    } else if (op=="PRIVMETH") {
        fn=pop(); st=0; kind=b
        if (length(kind)==2) { st=1; kind=substr(kind,2,1) }
        class_privmeth(S[SP-1],S[SP],a,kind,st,fn)
    } else if (op=="AUTODEF") {
        fn=pop(); k=pop()
        class_auto_define(S[SP-1],S[SP],b+0,k,fn)
    } else if (op=="FIELDDEF") {
        fn=pop(); k=pop()
        class_fielddef(S[SP-1],S[SP],a,b+0,k,fn)
    } else if (op=="STATICINIT") {
        p=pop(); class_staticinit(S[SP])
    } else if (op=="SUPERCTOR") class_superctor()
    else if (op=="SUPERCALL") class_super_invoke(a+0,0)
    else if (op=="SUPERCALLA") class_super_invoke(0,1)
    else if (op=="SUPERBIND") class_superbind()
    else if (op=="SUPERPROP") class_superprop()
}

# ------------------------------------------------------------ frames and this

function class_fn_at(fr,   f) {
    f=CurrentFn[fr]?CurrentFn[fr]:EvalFn[fr]
    if (f && Code[f] && Arrow[Code[f]]) f=ArrowOuter[f]
    return f
}
function class_nt_at(fr,   u) {
    if (Target[fr]) return Target[fr]
    u=Unit[fr]
    if (Arrow[u] && CurrentFn[fr]) return ArrowTarget[CurrentFn[fr]]?ArrowTarget[CurrentFn[fr]]:U
    if (EvalNT[fr]) return EvalNT[fr]
    return U
}
function class_newtarget() { return class_nt_at(FP) }
function class_capture(f) {
    ArrowOuter[f]=class_fn_at(FP); ArrowTarget[f]=class_nt_at(FP)
}
function class_evalframe(cf) {
    EvalFn[FP]=class_fn_at(cf); EvalNT[FP]=class_nt_at(cf)
}
function class_this(   e,k) {
    if (Receiver[FP]) return Receiver[FP]
    k=str("%this"); e=resolve(Env[FP],k)
    if (e && Cell[e,k]) return Cell[e,k]
    return fail("ReferenceError","Must call super constructor in derived class before accessing 'this' or returning from derived constructor")
}
function class_bindthis(v,   e,k) {
    k=str("%this"); e=resolve(Env[FP],k)
    if (!e) return fail("SyntaxError","'super' keyword unexpected here")
    if (Cell[e,k]) return fail("ReferenceError","Super constructor may only be called once")
    Cell[e,k]=v
    if (!Receiver[FP]) Receiver[FP]=v
    return v
}
# 1 (with a pending TypeError) when a class constructor is called without new
function class_nocall(fn,nt) {
    if (nt || !ClsDef[fn]) return 0
    fail("TypeError","Class constructor cannot be invoked without 'new'")
    return 1
}
function class_enter(fn,e,self,nt) {
    bind(e,str("%nt"),"const",nt?nt:U)
    if (ClsDerived[fn]) bind(e,str("%this"),"let",0)
    else class_fields(fn,self)
}
function class_ctor_result(v,   fn) {
    if (isobj(v)) return v
    fn=CurrentFn[FP]
    if (!ClsDerived[fn]) return Receiver[FP]
    if (v!=U) return fail("TypeError","Derived constructors may only return object or undefined")
    return class_this()
}

# ------------------------------------------------------------ class definition

function class_create(u,derived,   sup,pp,cp,f,proto) {
    pp=I[R,"Object.prototype"]; cp=I[R,"Function.prototype"]
    if (derived) {
        sup=pop()
        if (EX) return
        if (sup==NIL) pp=NIL
        else {
            if (!isctor(sup)) return class_bad("Class extends value is not a constructor or null")
            pp=get(sup,str("prototype"))
            if (EX) return
            if (pp!=NIL && !isobj(pp)) return class_bad("Class extends value does not have valid prototype property")
            cp=sup
        }
    }
    proto=obj(pp,"Object")
    f=func_obj(Fname[u],(u in Length)?Length[u]:Params[u])
    Proto[f]=cp; Code[f]=u; Captured[f]=Env[FP]
    ClsDef[f]=1; ClsDerived[f]=derived; HomeObject[f]=proto
    ClsIN[f]=0; ClsPN[f]=0; ClsSN[f]=0
    define(f,str("prototype"),proto,"")
    define(proto,str("constructor"),f,"wc")
    push(f); push(proto)
}
function class_bad(msg) { fail("TypeError",msg) }

function class_privname(a,   k,e) {
    k=str(substr(a,1,1)=="#"?a:"#" a)
    e=resolve(Env[FP],k)
    if (!e) return fail("SyntaxError","Private field '" a "' must be declared in an enclosing class")
    return Cell[e,k]
}
function class_haspriv(e) {
    while (e) { if (HasPriv[e]) return 1; e=Outer[e] }
    return 0
}
function class_privdecl(a,   n,k,f,pn) {
    n=substr(a,1,1)=="#"?a:"#" a
    k=str(n); f=S[SP-1]
    if (SP>1 && ClsDef[f] && (f,n) in ClsPD) pn=ClsPD[f,n]
    else {
        pn=alloc("symbol"); Desc[pn]=k; PrivName[pn]=1
        if (SP>1 && ClsDef[f]) ClsPD[f,n]=pn
    }
    bind(Env[FP],k,"const",pn)
    HasPriv[Env[FP]]=1
}

# ------------------------------------------------------------ methods

function class_setname(fn,key,prefix,   n) {
    if (T[key]=="symbol") n=PrivName[key]?text(Desc[key]):(Desc[key]==U?"":"[" text(Desc[key]) "]")
    else n=text(key)
    define(fn,str("name"),str(prefix n),"c")
}
# Define method/getter/setter fn at target.  kind m|g|s, en "1" for enumerable.
function class_defmethod(target,key,fn,kind,en,   ok,pre) {
    if (EX) return 0
    pre=(kind=="g"?"get ":(kind=="s"?"set ":""))
    class_setname(fn,key,pre); HomeObject[fn]=target
    if (kind=="g") ok=ob_defown(target,key,0,U,1,fn,0,U,"",en,"1")
    else if (kind=="s") ok=ob_defown(target,key,0,U,0,U,1,fn,"",en,"1")
    else ok=ob_defown(target,key,1,fn,0,U,0,U,"1",en,"1")
    if (!EX && !ok) fail("TypeError","Cannot redefine property: " ob_kn(key))
    return ok
}
function class_privmeth(f,proto,a,kind,st,fn,   pn,k,pre,o) {
    if (EX) return
    pn=class_privname(a)
    if (EX) return
    pre=(kind=="g"?"get ":(kind=="s"?"set ":""))
    class_setname(fn,pn,pre)
    o=st?f:proto; HomeObject[fn]=o
    if (st) { class_pmadd(f,pn,kind,fn); return }
    if (!((f,pn) in ClsPQ)) { ClsPQ[f,pn]=1; ClsPL[f,++ClsPN[f]]=pn }
    ClsPF[f,pn,kind]=fn
}
# add a private method/accessor half to object o, merging getter+setter pairs
function class_pmadd(o,pn,kind,fn) {
    if ((o,pn) in PrivK) {
        if (PrivK[o,pn]=="a" && kind!="m" && ((kind=="g" && PrivG[o,pn]==U) || (kind=="s" && PrivS[o,pn]==U))) {
            if (kind=="g") PrivG[o,pn]=fn
            else PrivS[o,pn]=fn
            return
        }
    return fail("TypeError","Cannot initialize " text(Desc[pn]) " twice on the same object")
  }
  if (!ob_isext(o)) {
    if (EX) return
    return fail("TypeError","Cannot add private element to nonextensible object")
  }
  if (kind=="m") { PrivK[o,pn]="m"; PrivV[o,pn]=fn }
    else {
        PrivK[o,pn]="a"; PrivG[o,pn]=(kind=="g"?fn:U); PrivS[o,pn]=(kind=="s"?fn:U)
    }
}
function class_auto_define(f,proto,st,key,fn,   bp,gf,sf,target,i) {
    if (EX) return
    bp=alloc("symbol"); Desc[bp]=str("#accessor"); PrivName[bp]=1
    gf=native("auto.get","get",0); AutoSlot[gf]=bp
    sf=native("auto.set","set",1); AutoSlot[sf]=bp
    class_setname(gf,key,"get ")
    class_setname(sf,key,"set ")
    target=st?f:proto
    if (!ob_defown(target,key,0,U,1,gf,1,sf,"","","1") && !EX)
        fail("TypeError","Cannot define auto-accessor " ob_kn(key))
    if (EX) return
    if (st) {
        i=++ClsSN[f]; ClsSK[f,i]=bp; ClsSI[f,i]=fn; ClsSB[f,i]=0
    } else {
        i=++ClsIN[f]; ClsIK[f,i]=bp; ClsII[f,i]=fn
    }
}
function class_fielddef(f,proto,a,st,key,fn,   i) {
    if (EX) return
    if (a=="block") key=U
    else if (fn!=U) HomeObject[fn]=st?f:proto
    if (fn!=U && a=="block") HomeObject[fn]=f
    if (st) {
        i=++ClsSN[f]; ClsSK[f,i]=key; ClsSI[f,i]=fn; ClsSB[f,i]=(a=="block")
    } else {
        i=++ClsIN[f]; ClsIK[f,i]=key; ClsII[f,i]=fn
    }
}

# ------------------------------------------------------------ private elements

function class_priv_missing(pn,   m) {
    return fail("TypeError","Cannot access private member " text(Desc[pn]) " from an object whose class did not declare it")
}
function class_priv_get(o,pn,   g) {
    if (!isobj(o)) {
        if (o==U || o==NIL) return fail("TypeError","Cannot read properties of " T[o] " (reading '" text(Desc[pn]) "')")
        return class_priv_missing(pn)
    }
    if (!((o,pn) in PrivK)) return class_priv_missing(pn)
    if (PrivK[o,pn]!="a") return PrivV[o,pn]
    g=PrivG[o,pn]
    if (g==U) return fail("TypeError","'" text(Desc[pn]) "' was defined without a getter")
    return invoke(g,o,0)
}
function class_priv_put(o,pn,v,   s) {
    if (!isobj(o)) {
        if (o==U || o==NIL) return fail("TypeError","Cannot set properties of " T[o] " (setting '" text(Desc[pn]) "')")
        return class_priv_missing(pn)
    }
    if (!((o,pn) in PrivK)) return class_priv_missing(pn)
    if (PrivK[o,pn]=="f") { PrivV[o,pn]=v; return v }
    if (PrivK[o,pn]=="m") return fail("TypeError","Private method '" text(Desc[pn]) "' is not writable")
    s=PrivS[o,pn]
    if (s==U) return fail("TypeError","'" text(Desc[pn]) "' was defined without a setter")
    invoke(s,o,1,v)
    return v
}
function class_priv_fieldadd(o,pn,v) {
  if ((o,pn) in PrivK) return fail("TypeError","Cannot initialize " text(Desc[pn]) " twice on the same object")
  if (!ob_isext(o)) {
    if (EX) return
    return fail("TypeError","Cannot add private element to nonextensible object")
  }
  PrivK[o,pn]="f"; PrivV[o,pn]=v
}

# ------------------------------------------------------------ fields

# an initializer whose whole body is one anonymous function definition names it after the key
function class_anonfn(init,   u,s) {
    if (init in ClsAnon) return ClsAnon[init]
    u=Code[init]; s=Start[u]
    ClsAnon[init]=(Op[s]=="FUNC" && Op[s+1]=="RET" && Fname[A[s]]=="")
    return ClsAnon[init]
}
function class_fieldvalue(self,key,init,   v) {
    if (init==U) return U
    v=invoke(init,self,0)
    if (!EX && T[v]=="function" && class_anonfn(init)) class_setname(v,key,"")
    return v
}
function class_fieldadd(o,key,v) {
    if (PrivName[key]) return class_priv_fieldadd(o,key,v)
    if (!define(o,key,v,"wec") && !EX) fail("TypeError","Cannot define property " ob_kn(key) ", object is not extensible")
}
# InitializeInstanceElements(self, constructor fn)
function class_fields(fn,self,   i,pn,v,k) {
    if (!ClsDef[fn]) return
    for (i=1;i<=ClsPN[fn];i++) {
        pn=ClsPL[fn,i]
        if ((fn,pn,"m") in ClsPF) class_pmadd(self,pn,"m",ClsPF[fn,pn,"m"])
        else {
            if ((fn,pn,"g") in ClsPF) class_pmadd(self,pn,"g",ClsPF[fn,pn,"g"])
            if (!EX && (fn,pn,"s") in ClsPF) class_pmadd(self,pn,"s",ClsPF[fn,pn,"s"])
        }
        if (EX) return
    }
    for (i=1;i<=ClsIN[fn];i++) {
        k=ClsIK[fn,i]
        v=class_fieldvalue(self,k,ClsII[fn,i])
        if (EX) return
        class_fieldadd(self,k,v)
        if (EX) return
    }
}
function class_staticinit(f,   i,v,k) {
    for (i=1;i<=ClsSN[f] && !EX;i++) {
        if (ClsSB[f,i]) { invoke(ClsSI[f,i],f,0); continue }
        k=ClsSK[f,i]
        v=class_fieldvalue(f,k,ClsSI[f,i])
        if (EX) return
        class_fieldadd(f,k,v)
    }
}

# ------------------------------------------------------------ super

function class_superctor(   fn) {
    fn=class_fn_at(FP)
    push(ob_gpo(fn))
}
function class_super_invoke(argc,arr,   i,n,fn,nt,r,j,av) {
    if (arr) {
        av=pop(); n=ALen[av]; i=SP
        for (j=0;j<n;j++) push(get(av,str(j "")))
        argc=n; fn=S[i]
    } else {
        i=SP-argc; fn=S[i]
    }
    if (EX) { SP=i-1; return }
    nt=class_nt_at(FP)
    r=start_call(fn,U,i,argc,nt,i-1,0)
    if (r) { SP=i-1; push(r) }
}
function class_superbind(   fn,r) {
    r=pop()
    if (EX) return
    fn=class_fn_at(FP)
    class_bindthis(r)
    if (EX) return
    class_fields(fn,r)
    if (EX) return
    push(r)
}
function class_superprop(   k,t,h,home,base) {
    k=pop()
    t=pop()
    if (EX) return
    home=HomeObject[class_fn_at(FP)]
    if (!home) { fail("SyntaxError","'super' keyword unexpected here"); return }
    base=ob_gpo(home)
    if (EX) return
    if (T[k]!="object" && T[k]!="function") {
        k=tokey(k)
        if (EX) return
    }
    h=alloc("superref"); SupThis[h]=t; SupBase[h]=base
    push(k); Ref[SP]="super"; Base[SP]=h
}
function class_super_get(h,k) {
    if (SupBase[h]==NIL) return fail("TypeError","Cannot read properties of null (reading '" ob_kn(k) "')")
    return ob_get(SupBase[h],k,SupThis[h])
}
function class_super_put(h,k,v,strict,   ok) {
    if (SupBase[h]==NIL) return fail("TypeError","Cannot set properties of null (setting '" ob_kn(k) "')")
    ok=ob_set(SupBase[h],k,v,SupThis[h])
    if (!EX && !ok && strict) fail("TypeError","Cannot assign to read only property '" ob_kn(k) "' of object")
    return v
}
function class_super_self(h) { return SupThis[h] }
function class_super_delete() { return fail("ReferenceError","Unsupported reference to 'super'") }
