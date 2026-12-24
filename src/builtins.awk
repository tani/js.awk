function callable(f) { return T[f]=="function" }
function isctor(f) {
    if (!callable(f)) return 0
    if (Kind[f]=="Proxy") return proxy_isctor(f)
    if (BoundFn[f]) return isctor(BoundFn[f])
    if (Code[f]) return !Arrow[Code[f]] && !Generator[Code[f]] && !Async[Code[f]] && FKind[Code[f]]!~/^(method|get|set|field|static)$/
    return Native[f]=="Proxy" || own(f,str("prototype"))
}
function ordinary_proto(nt,name,   p) {
    if (nt) {
        if (!PrototypeKey) PrototypeKey=str("prototype")
        if (Kind[nt]!="Proxy" && ((nt,PrototypeKey) in Attr) && !index(Attr[nt,PrototypeKey],"a"))
            p=Prop[nt,PrototypeKey]
        else p=get(nt,PrototypeKey)
        if (isobj(p)) return p
    }
    p=nt?shr_fnrealm(nt):R
    if (EX || FAULT) return U
    return I[p,name]
}
function func_obj(name,arity,   f) {
    f=obj(I[R,"Function.prototype"],"Function"); T[f]="function"; FnRealm[f]=R
    define(f,str("length"),num(arity),"c"); define(f,str("name"),str(name),"c")
    return f
}
function native(dispatch,name,arity,   f) {
    f=func_obj(name,arity); Native[f]=dispatch; return f
}
function method(owner,name,dispatch,arity,    f) {
    f=native(dispatch,name,arity); define(owner,str(name),f,"wc"); return f
}
function global(name,id) { define(Global[R],str(name),id,"wc"); return id }
function ctor(name,arity,    f,p) {
    I[R,name]=f=global(name,native(name,name,arity))
    if (name=="Symbol") define(f,str("length"),num(0),"c")
    p=I[R,name ".prototype"]
    if (!p) I[R,name ".prototype"]=p=obj(I[R,"Object.prototype"],"Object")
    define(f,str("prototype"),p,""); define(p,str("constructor"),f,"wc")
    return f
}
function symbol_new(desc,    s) { s=alloc("symbol"); Desc[s]=desc; return s }
function js_realm(parent,   old,r,p,f,i,n,names,k,o,x) {
    old=R; r=R=++RealmCount
    p=I[R,"Object.prototype"]=obj(NIL,"Object")
    Global[R]=obj(p,"global"); RootEnv[R]=new_env(0); EnvGlobal[RootEnv[R]]=Global[R]
    VarScope[RootEnv[R]]=1
    I[R,"Function.prototype"]=f=obj(p,"Function"); T[f]="function"; Native[f]="Function.prototype"; FnRealm[f]=R
    define(f,str("length"),num(0),"c"); define(f,str("name"),str(""),"c")
    ctor("Object",1); ctor("Function",1)
    global("globalThis",Global[R]); global("print",native("print","print",1)); global("eval",native("eval","eval",1))
    define(Global[R],str("undefined"),U,""); define(Global[R],str("NaN"),NAN,""); define(Global[R],str("Infinity"),PINF,"")
    method(f,"call","Function.call",1); method(f,"apply","Function.apply",2)
    method(f,"bind","Function.bind",1); method(f,"toString","Function.toString",0)
    n=split("Array Boolean String Number BigInt Symbol Promise Error EvalError RangeError ReferenceError SyntaxError TypeError URIError AggregateError",names," ")
    for (i=1;i<=n;i++) {
        k=names[i]; ctor(k,k=="AggregateError"?2:1); o=I[R,k ".prototype"]
        if (k~/Error$/) {
            if (k!="Error") { Proto[o]=I[R,"Error.prototype"]; Proto[I[R,k]]=I[R,"Error"] }
            define(o,str("name"),str(k),"wc"); define(o,str("message"),str(""),"wc")
        }
        if (k=="String" || k=="Boolean" || k=="Number" || k=="Symbol" || k=="BigInt") {
            method(o,"valueOf",k ".valueOf",0); method(o,"toString",k ".toString",0)
        }
    }
    Kind[I[R,"Array.prototype"]]="Array"; ALen[I[R,"Array.prototype"]]=0
    Kind[I[R,"Number.prototype"]]="Number"; Kind[I[R,"Boolean.prototype"]]="Boolean"
    Kind[I[R,"String.prototype"]]="String"
    Box[I[R,"Number.prototype"]]=num(0); Box[I[R,"Boolean.prototype"]]=FALSE
    Box[I[R,"String.prototype"]]=str(""); define(I[R,"String.prototype"],str("length"),num(0),"")
    method(I[R,"Error.prototype"],"toString","Error.toString",0)
    method(I[R,"Error"],"isError","Error.isError",1)
    accessor(I[R,"Error.prototype"],str("stack"),native("Error.getStack","get stack",0),native("Error.setStack","set stack",1),"c")
    method(I[R,"Symbol"],"for","Symbol.for",1); method(I[R,"Symbol"],"keyFor","Symbol.keyFor",1)
    n=split("asyncIterator hasInstance isConcatSpreadable iterator match matchAll replace search species split toPrimitive toStringTag unscopables dispose asyncDispose",names," ")
    for (i=1;i<=n;i++) {
        k=names[i]; if (!W[k]) W[k]=symbol_new(str("Symbol." k))
        I[R,"Symbol." k]=W[k]; define(I[R,"Symbol"],str(k),W[k],"")
    }
    define(I[R,"Symbol.prototype"],W["toStringTag"],str("Symbol"),"c")
    define(f,W["hasInstance"],native("hasInstance","[Symbol.hasInstance]",1),"")
    x=I[R,"ThrowTypeError"]=native("ThrowTypeError","",0)
    define(x,str("length"),num(0),""); define(x,str("name"),str(""),""); FrozenExt[x]=1
    accessor(f,str("arguments"),x,x,"c"); accessor(f,str("caller"),x,x,"c")
    define(I[R,"Symbol.prototype"],W["toPrimitive"],native("Symbol.valueOf","[Symbol.toPrimitive]",1),"c")
    accessor(I[R,"Symbol.prototype"],str("description"),native("Symbol.description","get description",0),U,"c")
    o=HostObject[R]=global("$262",obj(p,"Object")); define(o,str("global"),Global[R],"wec")
    method(o,"evalScript","$262.evalScript",1); method(o,"createRealm","$262.createRealm",0)
    method(o,"detachArrayBuffer","$262.detachArrayBuffer",1); method(o,"gc","$262.gc",0)
    x=native("AbstractModuleSource","AbstractModuleSource",0); define(o,str("AbstractModuleSource"),x,"wec")
    p=obj(p,"Object"); define(x,str("prototype"),p,""); define(p,str("constructor"),x,"wc")
    accessor(p,W["toStringTag"],native("AbstractModuleSource.tag","get [Symbol.toStringTag]",0),U,"c")
    object_init(); big_init(); col_init(); seq_init(); lib_init(); promise_init(); regex_init(); buffer_init(); date_init(); gc_init()
    extra_init()
    p=I[R,"Generator.prototype"]=obj(I[R,"Iterator.prototype"],"Object")
    define(p,W["toStringTag"],str("Generator"),"c")
    method(p,"next","Generator.next",1); method(p,"throw","Generator.throw",1); method(p,"return","Generator.return",1)
    function_family("GeneratorFunction","generator",p)
    function_family("AsyncFunction","async",0)
    o=I[R,"AsyncIterator.prototype"]=obj(I[R,"Object.prototype"],"Object")
    extra_async_iterator(o)
    define(o,W["asyncIterator"],native("identity","[Symbol.asyncIterator]",0),"wc")
    p=I[R,"AsyncGenerator.prototype"]=obj(o,"Object")
    define(p,W["toStringTag"],str("AsyncGenerator"),"c")
    method(p,"next","AsyncGenerator.next",1); method(p,"throw","AsyncGenerator.throw",1)
    method(p,"return","AsyncGenerator.return",1)
    function_family("AsyncGeneratorFunction","asyncgenerator",p)
    R=old; return r
}
function function_family(name,kind,iterator,   f,p) {
    f=I[R,name]=native("DynamicFunction",name,1); DynamicKind[f]=kind
    Proto[f]=I[R,"Function"]
    p=I[R,name ".prototype"]=obj(I[R,"Function.prototype"],"Object")
    define(f,str("prototype"),p,""); define(p,str("constructor"),f,"c")
    define(p,W["toStringTag"],str(name),"c")
    if (iterator) {
        define(p,str("prototype"),iterator,"c")
        define(iterator,str("constructor"),p,"c")
    }
}
# Capture source locations at construction, without consulting observable
# name/message properties on the receiver or its prototype chain.
function error_stack(   i,u,path,frames) {
    for (i=FP;i>0 && i>FP-10;i--) {
        u=Unit[i]; path=UnitFile[ScriptRoot[SrcId[u]]]
        frames=frames (frames!=""?"\n":"") "    at " Fname[u] " (" (path!=""?path:CurrentFile) ":" Line[PC[i]-1] ")"
    }
    return frames!=""?frames:CurrentFile ":" ERRLINE
}
function error_set_stack(o,v,   k) {
    if (!isobj(o) || o==I[R,"Error.prototype"] || T[v]!="string") return fail("TypeError","invalid stack assignment")
    k=str("stack")
    if (own(o,k)) put(o,k,v,1)
    else if (!EX && !define(o,k,v,"wec")) return fail("TypeError","cannot define stack")
    return U
}
function js_error(name,msg,   o) {
    o=obj(I[R,name ".prototype"],"Error")
    if (msg!=U) define(o,str("message"),msg,"wc")
    return o
}
function fail(name,msg) {
    if (!EX && !FAULT) EX=js_error(name,str(msg))
    return U
}
function box(v,   k,o) {
    if (isobj(v)) return v
    if (v==NIL || v==U) return fail("TypeError","cannot convert null or undefined to object")
    k=T[v]; k=(k=="bigint"?"BigInt":toupper(substr(k,1,1)) substr(k,2))
    o=obj(I[R,k ".prototype"],k); Box[o]=v
    if (k=="String") define(o,str("length"),num(str_len(v)),"")
    return o
}
function primitive(v,hint,   fn,x,i) {
    if (!isobj(v)) return v
    fn=get(v,W["toPrimitive"])
    if (EX || FAULT) return U
    if (fn!=U && fn!=NIL) {
        if (!callable(fn)) return fail("TypeError","@@toPrimitive is not callable")
        x=invoke(fn,v,1,str(hint)); if (EX || FAULT || !isobj(x)) return x
        return fail("TypeError","invalid primitive result")
    }
    for (i=0;i<2;i++) {
        fn=get(v,str((hint=="string")!=i?"toString":"valueOf"))
        if (EX || FAULT) return U
        if (callable(fn)) { x=invoke(fn,v,0); if (EX || FAULT || !isobj(x)) return x }
    }
    return fail("TypeError","cannot convert object to primitive")
}
function symbol_string(v) { return str("Symbol(" (Desc[v]==U?"":text(Desc[v])) ")") }
function direct_eval(s,indirect,   context,u,e,depth,caller,fn) {
    if (T[s]!="string") return s
    caller=Unit[FP]; context="eval"
    if (!indirect) {
        fn=class_fn_at(FP)
        if (Strict[caller] || (caller==FP && StrictNow[caller])) context=context " strict"
        if (fn) context=context " fn"
        if ((fn in HomeObject) && HomeObject[fn]) context=context " method"
        if (ClsDerived[fn]) context=context " ctor"
        if (FKind[Code[fn]]~/^(static|field)$/) context=context " field"
        if (class_haspriv(Env[FP])) context=context " priv"
    }
    u=js_parse(text(s),context,R)
    if (EX || FAULT) return U
    ScriptRoot[SrcId[u]]=ScriptRoot[SrcId[caller]]
    depth=FP; e=new_env(indirect?RootEnv[R]:Env[FP]); instantiate(u,e)
    if (EX || FAULT) return U
    frame(u,e,indirect?Global[R]:Receiver[FP],0,SP)
    if (!indirect) class_evalframe(depth)
    return vm_loop(depth)
}
function eval_script(s,   u) {
    if (T[s]!="string") return s
    u=js_parse(text(s),"script",R)
    if (EX || FAULT) return U
    return js_run(u,R)
}
function DynamicKindName(k) {
    if (k=="generator") return "Generator"
    if (k=="async") return "Async"
    if (k=="asyncgenerator") return "AsyncGenerator"
    return ""
}
function native_name(f,   k,v) {
    if (Kind[f]=="Proxy" || BoundFn[f]) return ""
    k=str("name"); if (!own(f,k)) return ""
    v=get(f,k)
    if (EX || FAULT) return ""
    if (T[v]!="string") return ""
    v=text(v)
    if (v ~ /^((get|set) )?([A-Za-z_$][A-Za-z0-9_$]*|\[Symbol\.[A-Za-z]+\])$/) return v
    return ""
}
function function_op(name,self,argc,base,nt,   x,y,i,n,v,b,f,body,params,p,l) {
    x=arg(base,argc,1); y=arg(base,argc,2)
    if (name=="Function.prototype") return U
    if (name=="Function" || name=="DynamicFunction") {
        if (name=="Function") DynamicKind[ActiveFn]=""
        for (i=1;i<argc;i++) params=params (i>1?",":"") text(tostr(S[base+i]))
        body=argc?text(tostr(S[base+argc])):""
        f=js_parse_function(DynamicKind[ActiveFn],params,body,R)
        if (EX || FAULT) return U
        f=closure(f,RootEnv[R])
        if (nt) {
            p=ordinary_proto(nt,(DynamicKind[ActiveFn]==""?"":DynamicKindName(DynamicKind[ActiveFn])) "Function.prototype")
            if (EX || FAULT) return U
            Proto[f]=p
        }
        return f
    }
    if (!callable(self)) return fail("TypeError","not callable")
    if (name=="Function.call") return vm_apply(self,x,base+1,argc?argc-1:0,0)
    if (name=="Function.apply") {
        if (y==U || y==NIL) return invoke(self,x,0)
        if (!isobj(y)) return fail("TypeError","arguments must be an object")
        if (Native[self]=="String.fromCodePoint" && Kind[y]=="Array") {
            v=seq_apply_fromcodepoint(y)
            if (v!=0) return v
        }
        n=int(N[tonum(get(y,str("length")))]); b=SP
        for (i=0;i<n && !EX;i++) push(get(y,str(i "")))
        v=vm_apply(self,x,b,SP-b,0); SP=b; return v
    }
    if (name=="Function.bind") {
        p=ob_gpo(self); if (EX || FAULT) return U
        l=0
        if (own(self,str("length"))) {
            v=get(self,str("length")); if (EX || FAULT) return U
            if (T[v]=="number") {
                if (v==PINF) l=PINF; else if (v==NINF || v==NAN) l=0
                else { l=N[v]; l=(l<0?-int(-l):int(l))-(argc?argc-1:0); l=l>0?l:0 }
                if (v!=PINF) l=num(l)
            }
        }
        if (!l) l=num(0)
        v=get(self,str("name")); if (EX || FAULT) return U
        f=func_obj("bound " (T[v]=="string"?text(v):""),0)
        define(f,str("length"),l,"c")
        Proto[f]=p
        Kind[f]="Bound"; BoundFn[f]=self; BoundThis[f]=x; BoundCount[f]=argc?argc-1:0
        for (i=2;i<=argc;i++) BoundArg[f,i-1]=S[base+i]
        return f
    }
    if (Code[self]) return str(js_source(Code[self]))
    v=native_name(self)
    return str("function " v "() { [native code] }")
}
function error_new(name,nt,argc,base,   agg,m,opts,errs,o,p,it,v,e) {
    agg=(name=="AggregateError")
    if (agg) { errs=arg(base,argc,1); m=arg(base,argc,2); opts=arg(base,argc,3) }
    else { m=arg(base,argc,1); opts=arg(base,argc,2) }
    p=ordinary_proto(nt,name ".prototype")
    if (EX || FAULT) return U
    o=obj(p,"Error")
    if (m!=U) { m=tostr(m); if (EX || FAULT) return U; define(o,str("message"),m,"wc") }
    if (isobj(opts) && has(opts,str("cause"))) {
        if (EX || FAULT) return U
        v=get(opts,str("cause")); if (EX || FAULT) return U
        define(o,str("cause"),v,"wc")
    }
    if (EX || FAULT) return U
    if (agg) {
        e=array()
        it=iter_open(errs); if (EX || FAULT) return U
        while (1) {
            v=iter_step(it); if (EX || FAULT) return U
            if (IterDone[it]) break
            append(e,v)
        }
        define(o,str("errors"),e,"wc")
    }
    return o
}
function builtin(name,self,argc,base,nt,   x,y,v,o,i,k,p,q,j,u) {
    x=arg(base,argc,1); y=arg(base,argc,2)
    if (name=="String.fromCharCode") return seq_s_fromcharcode(argc,base)
    if (name=="Global.decodeURIComponent" || name=="Global.decodeURI" || name=="Global.encodeURI" || name=="Global.encodeURIComponent")
        return lib_call(name,self,argc,base,nt)
    if (name=="Date" || substr(name,1,5)=="Date." || substr(name,1,9)=="Temporal.") return date_call(name,self,argc,base,nt)
    if (name=="auto.get") return class_priv_get(self,AutoSlot[ActiveFn])
    if (name=="auto.set") { class_priv_put(self,AutoSlot[ActiveFn],x); return U }
    if (name=="print") { v=tostr(x); if (!EX) output(v); return U }
    if (name=="eval") return direct_eval(x,1)
    if (name=="$262.evalScript") return eval_script(x)
    if (name=="$262.createRealm") return HostObject[js_realm(R)]
    if (name=="$262.detachArrayBuffer") return buffer_detach(x)
    if (name=="$262.gc") return fail("Error","forced collection unavailable")
    if (name=="AbstractModuleSource") return fail("TypeError","abstract constructor")
    if (name=="AbstractModuleSource.tag") return U
    if (name=="Error.getStack") {
        if (!isobj(self)) return fail("TypeError","invalid stack receiver")
        return Kind[self]=="Error"?str(ErrorStack[self]):U
    }
    if (name=="Error.setStack") return error_set_stack(self,x)
    if (name=="Function.caller") {
        for (i=FP;i>1;i--) if (CurrentFn[i]==self) {
            v=class_fn_at(i-1)
            if (!v || T[v]!="function" || !Code[v]) return NIL
            return (Strict[Code[v]] || Generator[Code[v]] || Async[Code[v]] || FnRealm[v]!=R)?NIL:v
        }
        return NIL
    }
    if (name=="Function.arguments") {
        for (i=FP;i>=1;i--) if (CurrentFn[i]==self) {
            if (FrameArgsObj[i]) return FrameArgsObj[i]
            v=obj(I[R,"Object.prototype"],"Arguments")
            for (j=1;j<=CallArgc[i];j++) define(v,str(j-1 ""),CallArg[i,j],"wec")
            define(v,str("length"),num(CallArgc[i]),"wc")
            if (Code[self] && !Strict[Code[self]]) define(v,str("callee"),self,"wc")
            FrameArgsObj[i]=v
            return v
        }
        return NIL
    }
    if (name=="ThrowTypeError") return fail("TypeError","restricted function property")
    if (name=="identity") return self
    if (name=="hasInstance") return bool(ordinary_hasinstance(self,x))
    if (name=="DynamicFunction" || name~/^Function(\.|$)/) return function_op(name,self,argc,base,nt)
    if (name~/^(Error|RangeError|ReferenceError|TypeError|SyntaxError|URIError|EvalError|AggregateError)$/) return error_new(name,nt,argc,base)
    if (name=="Error.isError") return bool(isobj(x) && Kind[x]=="Error")
    if (name=="Error.toString") {
        if (!isobj(self)) return fail("TypeError","invalid receiver")
        x=get(self,str("name")); if (EX || FAULT) return U
        p=x==U?"Error":text(tostr(x)); if (EX || FAULT) return U
        y=get(self,str("message")); if (EX || FAULT) return U
        q=y==U?"":text(tostr(y)); if (EX || FAULT) return U
        return str(p==""?q:(q==""?p:p ": " q))
    }
    if (name=="Symbol") {
        if (nt) return fail("TypeError","Symbol is not a constructor")
        return symbol_new(x==U?U:tostr(x))
    }
    if (name=="Symbol.for") {
        k=tostr(x); if (!Registry[k]) { v=Registry[k]=symbol_new(k); Registered[v]=k }
        return Registry[k]
    }
    if (name=="Symbol.keyFor") {
        if (T[x]!="symbol") return fail("TypeError","symbol required")
        return Registered[x]?Registered[x]:U
    }
    if (name=="String" || name=="Number" || name=="Boolean") {
        if (name=="String") v=!argc?str(""):(!nt && T[x]=="symbol"?symbol_string(x):tostr(x))
        if (name=="Number") v=!argc?num(0):(T[x]=="bigint"?big_tonumber(x):tonum(x))
        if (name=="Boolean") v=bool(truth(x))
        if (!nt) return v
        o=box(v); Proto[o]=ordinary_proto(nt,name ".prototype"); return o
    }
    if (name~/^(String|Number|BigInt|Boolean|Symbol)\.valueOf$/ || name~/^(String|Boolean|Symbol)\.toString$/ || name=="Symbol.description") {
        v=Box[self]?Box[self]:self; k=substr(name,1,index(name,".")-1)
        if (T[v]!=tolower(k)) return fail("TypeError","incompatible " k " receiver")
        if (name=="Symbol.description") return Desc[v]
        if (name~/valueOf$/) return v
        return T[v]=="symbol"?symbol_string(v):tostr(v)
    }
    if (name~/^Generator\./) return generator_step(self,substr(name,11),x)
    if (name~/^AsyncGenerator\./) return async_gen_request(self,substr(name,16),x)
    if (name=="gen.returned" || name=="gen.failed") return async_gen_returned(ActiveFn,name=="gen.failed",x)
    if (name=="module.import") return module_import(ActiveFn,x,y)
    if (name=="module.defer.ok") return module_defer_react(ActiveFn,x,1)
    if (name=="module.defer.no") return module_defer_react(ActiveFn,x,0)
    if (name=="module.ready" || name=="module.failed") return module_resume(ActiveFn,name=="module.failed",x)
    if (name=="module.done") {
        u=ModuleDoneOf[ActiveFn]
        if (u && ModuleStatus[u]==3) ModuleStatus[u]=4
        return U
    }
    if (name=="module.get") {
        if (ModuleGetterKey[ActiveFn]!=str("then") && !module_touch(ActiveFn)) return U
        return load_cell(ModuleGetterEnv[ActiveFn],ModuleGetterKey[ActiveFn])
    }
    if (name=="resume" || name=="rejectResume") return vm_resume(ActiveFn,x,name=="rejectResume")
    if (name=="asyncsync.ok" || name=="asyncsync.fail") return async_sync_react(ActiveFn,x,name=="asyncsync.fail")
    if ((v=object_call(name,self,argc,base,nt))) return v
    if (EX || FAULT) return U
    if ((v=big_call(name,self,argc,base,nt))) return v
    if (EX || FAULT) return U
    if ((v=seq_call(name,self,argc,base,nt))) return v
    if (EX || FAULT) return U
    if ((v=lib_call(name,self,argc,base,nt))) return v
    if (EX || FAULT) return U
    if ((v=col_call(name,self,argc,base,nt))) return v
    if (EX || FAULT) return U
    if ((v=promise_call(name,self,argc,base,nt))) return v
    if (EX || FAULT) return U
    if ((v=regex_call(name,self,argc,base,nt))) return v
    if (EX || FAULT) return U
    if ((v=buffer_call(name,self,argc,base,nt))) return v
    if (EX || FAULT) return U
    if ((v=date_call(name,self,argc,base,nt))) return v
    if (EX || FAULT) return U
    if ((v=gc_call(name,self,argc,base,nt))) return v
    if (EX || FAULT) return U
    if ((v=extra_call(name,self,argc,base,nt))) return v
    if (EX || FAULT) return U
    return unsupported("native " name)
}
