# Array and String built-ins (everything except the RegExp-driven String methods
# and the String constructor, which live elsewhere).  Prefix: seq.

# ---------------------------------------------------------------------------
# Initialization
# ---------------------------------------------------------------------------
function seq_init(   ap,sp,ar,st,ip,aip,sip,u,i,n,names,wsl) {
    SeqKLength=str("length"); SeqKConstructor=str("constructor"); SeqKValue=str("value")
    SeqKDone=str("done"); SeqKNext=str("next"); SeqKReturn=str("return"); SeqKRaw=str("raw")
    SeqKJoin=str("join"); SeqKToLocale=str("toLocaleString"); SeqKPrototype=str("prototype")
    SeqKZero=str("0")
    SeqMax=9007199254740991
    if (!SeqReady) {
        SeqReady=1
        n=split("0009 000b 000c 0020 00a0 feff 1680 2000 2001 2002 2003 2004 2005 2006 2007 2008 2009 200a 202f 205f 3000 000a 000d 2028 2029",wsl," ")
        for (i=1;i<=n;i++) SeqWS[wsl[i]]=1
        for (i=65;i<=90;i++) {
            SeqLoTab[sprintf("%04x",i)]=sprintf("%04x",i+32)
            SeqUpTab[sprintf("%04x",i+32)]=sprintf("%04x",i)
        }
    }
    ap=I[R,"Array.prototype"]; ar=I[R,"Array"]; sp=I[R,"String.prototype"]; st=I[R,"String"]
    ip=I[R,"Iterator.prototype"]
    SeqObjToString[R]=get(I[R,"Object.prototype"],str("toString"))

    # Array statics
    method(ar,"isArray","Array.isArray",1); method(ar,"of","Array.of",0)
    method(ar,"from","Array.from",1); method(ar,"fromAsync","Array.fromAsync",1)
    accessor(ar,W["species"],native("Array.species","get [Symbol.species]",0),U,"c")

    # Array.prototype
    n=split("at:1 concat:1 copyWithin:2 entries:0 every:1 fill:1 filter:1 find:1 findIndex:1 findLast:1 findLastIndex:1 flat:0 flatMap:1 forEach:1 includes:1 indexOf:1 join:1 keys:0 lastIndexOf:1 map:1 pop:0 push:1 reduce:1 reduceRight:1 reverse:0 shift:0 slice:2 some:1 sort:1 splice:2 toLocaleString:0 toReversed:0 toSorted:1 toSpliced:2 toString:0 unshift:1 values:0 with:2",names," ")
    for (i=1;i<=n;i++) {
        u=index(names[i],":")
        method(ap,substr(names[i],1,u-1),"Array." substr(names[i],1,u-1),substr(names[i],u+1)+0)
    }
    define(ap,W["iterator"],get(ap,str("values")),"wc")
    u=obj(NIL,"Object")
    n=split("at copyWithin entries fill find findIndex findLast findLastIndex flat flatMap includes keys toReversed toSorted toSpliced values",names," ")
    for (i=1;i<=n;i++) define(u,str(names[i]),TRUE,"wec")
    define(ap,W["unscopables"],u,"c")

    aip=I[R,"ArrayIteratorPrototype"]=obj(ip,"Object")
    method(aip,"next","ArrayIterator.next",0)
    define(aip,W["toStringTag"],str("Array Iterator"),"c")

    # String statics and prototype (String itself and valueOf/toString come from core)
    method(st,"fromCharCode","String.fromCharCode",1); method(st,"fromCodePoint","String.fromCodePoint",1)
    method(st,"raw","String.raw",1)
    n=split("at:1 charAt:1 charCodeAt:1 codePointAt:1 concat:1 endsWith:1 includes:1 indexOf:1 isWellFormed:0 lastIndexOf:1 localeCompare:1 normalize:0 padEnd:1 padStart:1 repeat:1 slice:2 startsWith:1 substring:2 substr:2 toLocaleLowerCase:0 toLocaleUpperCase:0 toLowerCase:0 toUpperCase:0 toWellFormed:0 trim:0 trimEnd:0 trimStart:0 anchor:1 big:0 blink:0 bold:0 fixed:0 fontcolor:1 fontsize:1 italics:0 link:1 small:0 strike:0 sub:0 sup:0",names," ")
    for (i=1;i<=n;i++) {
        u=index(names[i],":")
        method(sp,substr(names[i],1,u-1),"String." substr(names[i],1,u-1),substr(names[i],u+1)+0)
    }
    define(sp,str("trimLeft"),get(sp,str("trimStart")),"wc")
    define(sp,str("trimRight"),get(sp,str("trimEnd")),"wc")
    define(sp,W["iterator"],native("String.iterator","[Symbol.iterator]",0),"wc")

    sip=I[R,"StringIteratorPrototype"]=obj(ip,"Object")
    method(sip,"next","StringIterator.next",0)
    define(sip,W["toStringTag"],str("String Iterator"),"c")
}

# ---------------------------------------------------------------------------
# Dispatch
# ---------------------------------------------------------------------------
function seq_call(name,self,argc,base,nt,   p) {
    p=substr(name,1,6)
    if (name=="Array") return seq_array_ctor(argc,base,nt)
    if (p=="Array.") return seq_array_call(substr(name,7),self,argc,base)
    if (p=="String") {
        if (substr(name,7,1)==".") return seq_string_call(substr(name,8),self,argc,base)
        if (name=="StringIterator.next") return seq_si_next(self)
        return 0
    }
    if (name=="ArrayIterator.next") return seq_ai_next(self)
    return 0
}

function seq_array_call(m,self,argc,base) {
    if (m=="isArray") { m=isarray(arg(base,argc,1)); return (EX || FAULT) ? U : bool(m) }
    if (m=="map") return seq_a_map(self,argc,base)
    if (m=="push") return seq_a_push(self,argc,base)
    if (m=="forEach") return seq_a_each(self,argc,base,"forEach")
    if (m=="indexOf") return seq_a_indexof(self,argc,base)
    if (m=="slice") return seq_a_slice(self,argc,base)
    if (m=="join") return seq_a_join(self,argc,base)
    if (m=="concat") return seq_a_concat(self,argc,base)
    if (m=="filter") return seq_a_filter(self,argc,base)
    if (m=="pop") return seq_a_pop(self)
    if (m=="shift") return seq_a_shift(self)
    if (m=="unshift") return seq_a_unshift(self,argc,base)
    if (m=="splice") return seq_a_splice(self,argc,base)
    if (m=="includes") return seq_a_includes(self,argc,base)
    if (m=="every" || m=="some") return seq_a_each(self,argc,base,m)
    if (m=="find" || m=="findIndex" || m=="findLast" || m=="findLastIndex") return seq_a_find(self,argc,base,m)
    if (m=="reduce" || m=="reduceRight") return seq_a_reduce(self,argc,base,m=="reduceRight")
    if (m=="reverse") return seq_a_reverse(self)
    if (m=="sort") return seq_a_sort(self,argc,base)
    if (m=="toSorted") return seq_a_tosorted(self,argc,base)
    if (m=="toReversed") return seq_a_toreversed(self)
    if (m=="toSpliced") return seq_a_tospliced(self,argc,base)
    if (m=="with") return seq_a_with(self,argc,base)
    if (m=="at") return seq_a_at(self,argc,base)
    if (m=="fill") return seq_a_fill(self,argc,base)
    if (m=="copyWithin") return seq_a_copywithin(self,argc,base)
    if (m=="lastIndexOf") return seq_a_lastindexof(self,argc,base)
    if (m=="flat" || m=="flatMap") return seq_a_flat(self,argc,base,m=="flatMap")
    if (m=="keys" || m=="values" || m=="entries") return seq_a_iter(self,m)
    if (m=="toString") return seq_a_tostring(self)
    if (m=="toLocaleString") return seq_a_tolocale(self)
    if (m=="of") return seq_a_of(self,argc,base)
    if (m=="from") return seq_a_from(self,argc,base)
    if (m=="fromAsync") return seq_a_fromasync(self,argc,base)
    if (substr(m,1,2)=="fa") return seq_fa_call(m,argc,base)
    if (m=="species") return self
    return 0
}

function seq_string_call(m,self,argc,base) {
    if (m=="charAt") return seq_s_charat(self,argc,base)
    if (m=="charCodeAt") return seq_s_charcodeat(self,argc,base)
    if (m=="indexOf") return seq_s_indexof(self,argc,base)
    if (m=="slice") return seq_s_slice(self,argc,base)
    if (m=="substring") return seq_s_substring(self,argc,base)
    if (m=="toLowerCase" || m=="toLocaleLowerCase") return seq_s_case(self,"lower")
    if (m=="toUpperCase" || m=="toLocaleUpperCase") return seq_s_case(self,"upper")
    if (m=="concat") return seq_s_concat(self,argc,base)
    if (m=="startsWith" || m=="endsWith" || m=="includes") return seq_s_contains(self,argc,base,m)
    if (m=="trim" || m=="trimStart" || m=="trimEnd") return seq_s_trim(self,m)
    if (m=="at") return seq_s_at(self,argc,base)
    if (m=="codePointAt") return seq_s_codepointat(self,argc,base)
    if (m=="lastIndexOf") return seq_s_lastindexof(self,argc,base)
    if (m=="padStart" || m=="padEnd") return seq_s_pad(self,argc,base,m=="padStart")
    if (m=="repeat") return seq_s_repeat(self,argc,base)
    if (m=="substr") return seq_s_substr(self,argc,base)
    if (m=="normalize") return seq_s_normalize(self,argc,base)
    if (m=="localeCompare") return seq_s_localecompare(self,argc,base)
    if (m=="isWellFormed") return seq_s_wellformed(self,0)
    if (m=="toWellFormed") return seq_s_wellformed(self,1)
    if (m=="iterator") return seq_s_iter(self)
    if (m=="fromCharCode") return seq_s_fromcharcode(argc,base)
    if (m=="fromCodePoint") return seq_s_fromcodepoint(argc,base)
    if (m=="raw") return seq_s_raw(argc,base)
    if (m=="anchor") return seq_s_html(self,"a","name",arg(base,argc,1),1)
    if (m=="big") return seq_s_html(self,"big","","",0)
    if (m=="blink") return seq_s_html(self,"blink","","",0)
    if (m=="bold") return seq_s_html(self,"b","","",0)
    if (m=="fixed") return seq_s_html(self,"tt","","",0)
    if (m=="fontcolor") return seq_s_html(self,"font","color",arg(base,argc,1),1)
    if (m=="fontsize") return seq_s_html(self,"font","size",arg(base,argc,1),1)
    if (m=="italics") return seq_s_html(self,"i","","",0)
    if (m=="link") return seq_s_html(self,"a","href",arg(base,argc,1),1)
    if (m=="small") return seq_s_html(self,"small","","",0)
    if (m=="strike") return seq_s_html(self,"strike","","",0)
    if (m=="sub") return seq_s_html(self,"sub","","",0)
    if (m=="sup") return seq_s_html(self,"sup","","",0)
    return 0
}

# ---------------------------------------------------------------------------
# Shared helpers
# ---------------------------------------------------------------------------
# Integer-valued key string for index i (0 <= i < 2^53).
function seq_k(i,   k) {
    k=SeqKey[i]
    if (!k) { k=str(sprintf("%.0f",i+0)); SeqKey[i]=k }
    return k
}

# ToIntegerOrInfinity; infinities are clamped to +-1e300.  Callers test EX.
function seq_int(v,   n,x) {
    n=tonum(v)
    if (EX || FAULT) return 0
    if (same(n,NAN) || same(n,NZERO)) return 0
    if (same(n,PINF)) return 1e300
    if (same(n,NINF)) return -1e300
    x=N[n]
    x=x<0 ? -int(-x) : int(x)
    return x==0 ? 0 : x
}

# Sign of a comparator result (NaN counts as 0).
function seq_sign(n,   x) {
    if (same(n,NAN) || same(n,NZERO)) return 0
    if (same(n,PINF)) return 1
    if (same(n,NINF)) return -1
    x=N[n]
    return x<0 ? -1 : (x>0 ? 1 : 0)
}

# ToLength(Get(o,"length"))
function seq_len(o,   n) {
    n=seq_int(get(o,SeqKLength))
    if (n<0) return 0
    return n>SeqMax ? SeqMax : n
}

# Relative index clamped to [0,len] (for start/end style arguments).
function seq_rel(v,len,   r) {
    r=seq_int(v)
    if (r<0) { r+=len; return r<0 ? 0 : r }
    return r>len ? len : r
}

function seq_min(a,b) { return a<b ? a : b }
function seq_max(a,b) { return a>b ? a : b }

function seq_cdp(o,k,v) {
    if (define(o,k,v,"wec") || EX || FAULT) return
    fail("TypeError","cannot define property")
}

function seq_arraycreate(len,   o) {
    if (len>4294967295) return fail("RangeError","invalid array length")
    o=array()
    if (len>0) put(o,SeqKLength,num(len),1)
    return o
}

function seq_iterres(v,done,   o) {
    o=obj(I[R,"Object.prototype"],"Object")
    define(o,SeqKValue,v,"wec"); define(o,SeqKDone,bool(done),"wec")
    return o
}

# IteratorClose for a throw completion: errors from `return` are suppressed.
function seq_iterclose(it,   ex,m) {
    ex=EX; EX=0
    m=get(it,SeqKReturn)
    if (!EX && m!=U && m!=NIL && callable(m)) invoke(m,it,0)
    EX=ex
}

# ArraySpeciesCreate
function seq_species(orig,len,   c,r) {
    if (!isarray(orig)) return EX ? U : seq_arraycreate(len)
    c=get(orig,SeqKConstructor)
    if (EX || FAULT) return U
    if (isctor(c) && FnRealm[c]!=R && c==I[FnRealm[c],"Array"]) c=U
    if (isobj(c)) {
        c=get(c,W["species"])
        if (EX || FAULT) return U
        if (c==NIL) c=U
    }
    if (c==U) return seq_arraycreate(len)
    if (!isctor(c)) return fail("TypeError","species is not a constructor")
    return vm_construct(c,c,1,num(len))
}

function seq_callback(f) {
    if (callable(f)) return 1
    fail("TypeError","callback is not a function")
    return 0
}

# ---------------------------------------------------------------------------
# Array constructor and statics
# ---------------------------------------------------------------------------
function seq_array_ctor(argc,base,nt,   o,v,x,i) {
    o=array()
    if (nt) Proto[o]=ordinary_proto(nt,"Array.prototype")
    if (argc==1) {
        v=arg(base,argc,1)
        if (T[v]=="number") {
            if (same(v,NAN) || same(v,PINF) || same(v,NINF)) return fail("RangeError","invalid array length")
            x=same(v,NZERO) ? 0 : N[v]
            if (x<0 || x>4294967295 || x!=int(x)) return fail("RangeError","invalid array length")
            put(o,SeqKLength,v,1)
        } else {
            append(o,v)
        }
        return o
    }
    for (i=1;i<=argc;i++) append(o,S[base+i])
    return o
}

function seq_a_of(self,argc,base,   o,i) {
    if (isctor(self)) o=vm_construct(self,self,1,num(argc))
    else o=seq_arraycreate(argc)
    if (EX || FAULT) return U
    for (i=0;i<argc;i++) {
        seq_cdp(o,seq_k(i),S[base+i+1])
        if (EX || FAULT) return U
    }
    put(o,SeqKLength,num(argc),1)
    return o
}

function seq_a_from(self,argc,base,   items,mapfn,thisarg,mapping,m,o,it,nx,k,res,v,mv,len,al) {
    items=arg(base,argc,1); mapfn=arg(base,argc,2); thisarg=arg(base,argc,3)
    mapping=(mapfn!=U)
    if (mapping && !callable(mapfn)) return fail("TypeError","mapper is not a function")
    m=U
    if (items!=U && items!=NIL) {
        m=get(items,W["iterator"])
        if (EX || FAULT) return U
        if (m==NIL) m=U
        if (m!=U && !callable(m)) return fail("TypeError","@@iterator is not a function")
    }
    if (m!=U) {
        o=isctor(self) ? vm_construct(self,self,0) : array()
        if (EX || FAULT) return U
        it=invoke(m,items,0)
        if (EX || FAULT) return U
        if (!isobj(it)) return fail("TypeError","iterator is not an object")
        nx=get(it,SeqKNext)
        if (EX || FAULT) return U
        for (k=0;;k++) {
            if (k>=SeqMax) { fail("TypeError","too many elements"); seq_iterclose(it); return U }
            res=invoke(nx,it,0)
            if (EX || FAULT) return U
            if (!isobj(res)) return fail("TypeError","iterator result is not an object")
            v=truth(get(res,SeqKDone))
            if (EX || FAULT) return U
            if (v) {
                put(o,SeqKLength,num(k),1)
                return (EX || FAULT) ? U : o
            }
            v=get(res,SeqKValue)
            if (EX || FAULT) return U
            if (mapping) {
                v=invoke(mapfn,thisarg,2,v,num(k))
                if (EX || FAULT) { seq_iterclose(it); return U }
            }
            seq_cdp(o,seq_k(k),v)
            if (EX || FAULT) { seq_iterclose(it); return U }
        }
    }
    al=box(items)
    if (EX || FAULT) return U
    len=seq_len(al)
    if (EX || FAULT) return U
    o=isctor(self) ? vm_construct(self,self,1,num(len)) : seq_arraycreate(len)
    if (EX || FAULT) return U
    for (k=0;k<len;k++) {
        v=get(al,seq_k(k))
        if (EX || FAULT) return U
        if (mapping) {
            v=invoke(mapfn,thisarg,2,v,num(k))
            if (EX || FAULT) return U
        }
        seq_cdp(o,seq_k(k),v)
        if (EX || FAULT) return U
    }
    put(o,SeqKLength,num(len),1)
    return (EX || FAULT) ? U : o
}

# ---------------------------------------------------------------------------
# Array.fromAsync
#
# The algorithm is an async function over for-await, so it is compiled once per
# realm (on first use) from a fixed source text.  Every abstract operation it needs
# reaches it through the private helper object `h` whose natives are the "Array.fa*"
# builtins below; nothing the script can observe is looked up on user-visible objects.
# ---------------------------------------------------------------------------
function seq_fa_source(   r) {
    r=r "(function (h) { 'use strict'; return async function (C, asyncItems, mapfn, thisArg) {"
    r=r " var mapping = mapfn !== undefined;"
    r=r " if (mapping && !h.faCallable(mapfn)) h.faTypeError('Array.fromAsync: mapper is not callable');"
    r=r " var usingAsync = h.faMethod(asyncItems, h.asyncIterator);"
    r=r " var usingSync;"
    r=r " if (usingAsync === undefined) usingSync = h.faMethod(asyncItems, h.iterator);"
    r=r " var A, k = 0, len;"
    r=r " if (usingAsync !== undefined || usingSync !== undefined) {"
    r=r "  var isAsync = usingAsync !== undefined;"
    r=r "  var it = h.faCall0(isAsync ? usingAsync : usingSync, asyncItems);"
    r=r "  if (!h.faIsObject(it)) h.faTypeError('Array.fromAsync: iterator is not an object');"
    r=r "  A = h.faIsCtor(C) ? h.faConstruct(C) : h.faArray(0);"
    r=r "  var src = { [isAsync ? h.asyncIterator : h.iterator]: function () { return it; } };"
    r=r "  for await (var v of src) {"
    r=r "   if (k >= 9007199254740991) h.faTypeError('Array.fromAsync: too many elements');"
    r=r "   var mv = v;"
    r=r "   if (mapping) mv = await h.faCall2(mapfn, thisArg, v, k);"
    r=r "   h.faCdp(A, k, mv);"
    r=r "   k++;"
    r=r "  }"
    r=r "  h.faSetLen(A, k);"
    r=r "  return A;"
    r=r " }"
    r=r " var arrayLike = h.faToObject(asyncItems);"
    r=r " len = h.faLen(arrayLike);"
    r=r " A = h.faIsCtor(C) ? h.faConstruct(C, len) : h.faArray(len);"
    r=r " for (k = 0; k < len; k++) {"
    r=r "  var kv = await h.faGet(arrayLike, k);"
    r=r "  if (mapping) kv = await h.faCall2(mapfn, thisArg, kv, k);"
    r=r "  h.faCdp(A, k, kv);"
    r=r " }"
    r=r " h.faSetLen(A, len);"
    r=r " return A;"
    r=r "}; })"
    return r
}

function seq_fa_def(h,name,arity) {
    define(h,str(name),native("Array." name,name,arity),"wec")
}

function seq_a_fromasync(self,argc,base,   h,fn,impl,i,n,names) {
    impl=I[R,"Array.fromAsyncImpl"]
    if (!impl) {
        h=obj(NIL,"Object")
        n=split("faIsCtor:1 faCallable:1 faIsObject:1 faMethod:2 faCall0:2 faCall2:4 faConstruct:2 faArray:1 faCdp:3 faSetLen:2 faToObject:1 faLen:1 faGet:2 faTypeError:1",names," ")
        for (i=1;i<=n;i++) seq_fa_def(h,substr(names[i],1,index(names[i],":")-1),substr(names[i],index(names[i],":")+1)+0)
        define(h,str("asyncIterator"),W["asyncIterator"],"wec")
        define(h,str("iterator"),W["iterator"],"wec")
        fn=eval_script(str(seq_fa_source()))
        if (EX || FAULT) return U
        impl=invoke(fn,U,1,h)
        if (EX || FAULT) return U
        I[R,"Array.fromAsyncImpl"]=impl
    }
    return invoke(impl,U,4,self,arg(base,argc,1),arg(base,argc,2),arg(base,argc,3))
}

function seq_fa_call(m,argc,base,   a,b,c,d,v) {
    a=arg(base,argc,1); b=arg(base,argc,2); c=arg(base,argc,3); d=arg(base,argc,4)
    if (m=="faIsCtor") return bool(isctor(a))
    if (m=="faCallable") return bool(callable(a))
    if (m=="faIsObject") return bool(isobj(a))
    if (m=="faMethod") {
        v=get(a,b)
        if (EX || FAULT) return U
        if (v==NIL) return U
        if (v!=U && !callable(v)) return fail("TypeError","method is not callable")
        return v
    }
    if (m=="faCall0") return invoke(a,b,0)
    if (m=="faCall2") return invoke(a,b,2,c,d)
    if (m=="faConstruct") return argc>1 ? vm_construct(a,a,1,b) : vm_construct(a,a,0)
    if (m=="faArray") { v=seq_int(a); return (EX || FAULT) ? U : seq_arraycreate(v) }
    if (m=="faCdp") { seq_cdp(a,tokey(b),c); return U }
    if (m=="faSetLen") { put(a,SeqKLength,b,1); return U }
    if (m=="faToObject") return box(a)
    if (m=="faLen") { v=seq_len(a); return (EX || FAULT) ? U : num(v) }
    if (m=="faGet") return get(a,tokey(b))
    if (m=="faTypeError") return fail("TypeError",text(tostr(a)))
    return 0
}

# ---------------------------------------------------------------------------
# Array.prototype
# ---------------------------------------------------------------------------
function seq_a_at(self,argc,base,   o,len,k) {
    o=box(self); if (EX) return U
    len=seq_len(o); k=seq_int(arg(base,argc,1))
    if (EX || FAULT) return U
    if (k<0) k+=len
    if (k<0 || k>=len) return U
    return get(o,seq_k(k))
}

function seq_concatspreadable(e,   s) {
    if (!isobj(e)) return 0
    s=get(e,W["isConcatSpreadable"])
    if (EX || FAULT) return 0
    if (s!=U) return truth(s)
    return isarray(e)
}

function seq_a_concat(self,argc,base,   o,r,n,i,e,len,k,pk,sp) {
    o=box(self); if (EX) return U
    r=seq_species(o,0); if (EX || FAULT) return U
    n=0
    for (i=0;i<=argc;i++) {
        e=(i==0 ? o : S[base+i])
        sp=seq_concatspreadable(e)
        if (EX || FAULT) return U
        if (sp) {
            len=seq_len(e); if (EX || FAULT) return U
            if (n+len>SeqMax) return fail("TypeError","array too long")
            for (k=0;k<len;k++) {
                pk=seq_k(k)
                if (has(e,pk)) {
                    seq_cdp(r,seq_k(n),get(e,pk))
                    if (EX || FAULT) return U
                } else if (EX || FAULT) return U
                n++
            }
        } else {
            if (n>=SeqMax) return fail("TypeError","array too long")
            seq_cdp(r,seq_k(n),e)
            if (EX || FAULT) return U
            n++
        }
    }
    put(r,SeqKLength,num(n),1)
    return (EX || FAULT) ? U : r
}

function seq_a_copywithin(self,argc,base,   o,len,to,from,final,count,dir,fk,tk) {
    o=box(self); if (EX) return U
    len=seq_len(o); if (EX || FAULT) return U
    to=seq_rel(arg(base,argc,1),len); from=seq_rel(arg(base,argc,2),len)
    final=(arg(base,argc,3)==U) ? len : seq_rel(arg(base,argc,3),len)
    if (EX || FAULT) return U
    count=seq_min(final-from,len-to)
    dir=1
    if (from<to && to<from+count) { dir=-1; from+=count-1; to+=count-1 }
    while (count>0) {
        fk=seq_k(from); tk=seq_k(to)
        if (has(o,fk)) put(o,tk,get(o,fk),1)
        else if (!EX && !FAULT) remove(o,tk,1)
        if (EX || FAULT) return U
        from+=dir; to+=dir; count--
    }
    return o
}

function seq_a_fill(self,argc,base,   o,len,k,final) {
    o=box(self); if (EX) return U
    len=seq_len(o); if (EX || FAULT) return U
    k=seq_rel(arg(base,argc,2),len)
    final=(arg(base,argc,3)==U) ? len : seq_rel(arg(base,argc,3),len)
    if (EX || FAULT) return U
    for (;k<final;k++) {
        put(o,seq_k(k),arg(base,argc,1),1)
        if (EX || FAULT) return U
    }
    return o
}

# every / some / forEach
function seq_a_each(self,argc,base,m,   o,len,f,t,k,pk,v,r) {
    o=box(self); if (EX) return U
    len=seq_len(o); if (EX || FAULT) return U
    f=arg(base,argc,1); t=arg(base,argc,2)
    if (!seq_callback(f)) return U
    for (k=0;k<len;k++) {
        pk=seq_k(k)
        if (has(o,pk)) {
            v=get(o,pk)
            if (EX || FAULT) return U
            r=invoke(f,t,3,v,num(k),o)
            if (EX || FAULT) return U
            if (m=="every" && !truth(r)) return FALSE
            if (m=="some" && truth(r)) return TRUE
        } else if (EX || FAULT) return U
    }
    if (m=="every") return TRUE
    if (m=="some") return FALSE
    return U
}

function seq_a_map(self,argc,base,   o,len,f,t,r,k,pk,v) {
    o=box(self); if (EX) return U
    len=seq_len(o); if (EX || FAULT) return U
    f=arg(base,argc,1); t=arg(base,argc,2)
    if (!seq_callback(f)) return U
    r=seq_species(o,len); if (EX || FAULT) return U
    for (k=0;k<len;k++) {
        pk=seq_k(k)
        if (has(o,pk)) {
            v=get(o,pk)
            if (EX || FAULT) return U
            v=invoke(f,t,3,v,num(k),o)
            if (EX || FAULT) return U
            seq_cdp(r,pk,v)
        }
        if (EX || FAULT) return U
    }
    return r
}

function seq_a_filter(self,argc,base,   o,len,f,t,r,k,pk,v,sel,to) {
    o=box(self); if (EX) return U
    len=seq_len(o); if (EX || FAULT) return U
    f=arg(base,argc,1); t=arg(base,argc,2)
    if (!seq_callback(f)) return U
    r=seq_species(o,0); if (EX || FAULT) return U
    to=0
    for (k=0;k<len;k++) {
        pk=seq_k(k)
        if (has(o,pk)) {
            v=get(o,pk)
            if (EX || FAULT) return U
            sel=invoke(f,t,3,v,num(k),o)
            if (EX || FAULT) return U
            if (truth(sel)) {
                seq_cdp(r,seq_k(to),v); to++
            }
        }
        if (EX || FAULT) return U
    }
    return r
}

# find / findIndex / findLast / findLastIndex (holes are visited as undefined)
function seq_a_find(self,argc,base,m,   o,len,f,t,k,v,r,rev,idx) {
    o=box(self); if (EX) return U
    len=seq_len(o); if (EX || FAULT) return U
    f=arg(base,argc,1); t=arg(base,argc,2)
    if (!seq_callback(f)) return U
    rev=(m=="findLast" || m=="findLastIndex"); idx=(m ~ /Index$/)
    for (k=(rev?len-1:0); rev?k>=0:k<len; k+=(rev?-1:1)) {
        v=get(o,seq_k(k))
        if (EX || FAULT) return U
        r=invoke(f,t,3,v,num(k),o)
        if (EX || FAULT) return U
        if (truth(r)) return idx ? num(k) : v
    }
    return idx ? num(-1) : U
}

# FlattenIntoArray; returns the new target index or -1 on abrupt completion.
function seq_flatten(target,src,srclen,start,depth,mapper,t,   ti,k,pk,v,len,isarr) {
    ti=start
    for (k=0;k<srclen;k++) {
        pk=seq_k(k)
        if (has(src,pk)) {
            v=get(src,pk)
            if (EX || FAULT) return -1
            if (mapper) {
                v=invoke(mapper,t,3,v,num(k),src)
                if (EX || FAULT) return -1
            }
            isarr=0
            if (depth>0) { isarr=isarray(v); if (EX || FAULT) return -1 }
            if (isarr) {
                len=seq_len(v); if (EX || FAULT) return -1
                ti=seq_flatten(target,v,len,ti,depth-1,0,U)
                if (ti<0) return -1
            } else {
                if (ti>=SeqMax) { fail("TypeError","array too long"); return -1 }
                seq_cdp(target,seq_k(ti),v)
                if (EX || FAULT) return -1
                ti++
            }
        } else if (EX || FAULT) return -1
    }
    return ti
}

function seq_a_flat(self,argc,base,mapped,   o,len,f,t,depth,r) {
    o=box(self); if (EX) return U
    len=seq_len(o); if (EX || FAULT) return U
    f=0; t=U; depth=1
    if (mapped) {
        f=arg(base,argc,1); t=arg(base,argc,2)
        if (!seq_callback(f)) return U
    } else if (arg(base,argc,1)!=U) {
        depth=seq_int(arg(base,argc,1))
        if (EX || FAULT) return U
        if (depth<0) depth=0
    }
    r=seq_species(o,0); if (EX || FAULT) return U
    seq_flatten(r,o,len,0,depth,f,t)
    return (EX || FAULT) ? U : r
}

function seq_svz(a,b) { return equal(a,b) || (same(a,NAN) && same(b,NAN)) }

function seq_a_includes(self,argc,base,   o,len,n,k,v) {
    o=box(self); if (EX) return U
    len=seq_len(o); if (EX || FAULT) return U
    if (len==0) return FALSE
    n=seq_int(arg(base,argc,2)); if (EX || FAULT) return U
    if (n>=len) return FALSE
    k=n>=0 ? n : seq_max(len+n,0)
    for (;k<len;k++) {
        v=get(o,seq_k(k))
        if (EX || FAULT) return U
        if (seq_svz(v,arg(base,argc,1))) return TRUE
    }
    return FALSE
}

function seq_a_indexof(self,argc,base,   o,len,n,k,pk,v,x) {
    o=box(self); if (EX) return U
    len=seq_len(o); if (EX || FAULT) return U
    if (len==0) return num(-1)
    n=seq_int(arg(base,argc,2)); if (EX || FAULT) return U
    if (n>=len) return num(-1)
    k=n>=0 ? n : seq_max(len+n,0)
    x=arg(base,argc,1)
    for (;k<len;k++) {
        pk=seq_k(k)
        if (has(o,pk)) {
            v=get(o,pk)
            if (EX || FAULT) return U
            if (equal(v,x)) return num(k)
        } else if (EX || FAULT) return U
    }
    return num(-1)
}

function seq_a_lastindexof(self,argc,base,   o,len,n,k,pk,v,x) {
    o=box(self); if (EX) return U
    len=seq_len(o); if (EX || FAULT) return U
    if (len==0) return num(-1)
    n=argc>1 ? seq_int(S[base+2]) : len-1
    if (EX || FAULT) return U
    k=n>=0 ? seq_min(n,len-1) : len+n
    x=arg(base,argc,1)
    for (;k>=0;k--) {
        pk=seq_k(k)
        if (has(o,pk)) {
            v=get(o,pk)
            if (EX || FAULT) return U
            if (equal(v,x)) return num(k)
        } else if (EX || FAULT) return U
    }
    return num(-1)
}

function seq_a_join(self,argc,base,   o,len,sep,h,k,v,r) {
    o=box(self); if (EX) return U
    len=seq_len(o); if (EX || FAULT) return U
    sep=arg(base,argc,1)
    sep=(sep==U) ? "002c" : str_hex(tostr(sep))
    if (EX || FAULT) return U
    for (k=0;k<len;k++) {
        v=get(o,seq_k(k))
        if (EX || FAULT) return U
        if (v!=U && v!=NIL) {
            v=tostr(v)
            if (EX || FAULT) return U
            h=str_hex(v)
        } else h=""
        r=(k>0) ? r sep h : h
    }
    return str16(r)
}

function seq_a_tostring(self,   o,j) {
    o=box(self); if (EX) return U
    j=get(o,SeqKJoin)
    if (EX || FAULT) return U
    if (!callable(j)) j=SeqObjToString[R]!="" && callable(SeqObjToString[R]) ? SeqObjToString[R] : get(I[R,"Object.prototype"],str("toString"))
    return invoke(j,o,0)
}

function seq_a_tolocale(self,   o,len,k,v,f,r) {
    o=box(self); if (EX) return U
    len=seq_len(o); if (EX || FAULT) return U
    for (k=0;k<len;k++) {
        v=get(o,seq_k(k))
        if (EX || FAULT) return U
        if (v!=U && v!=NIL) {
            f=get(v,SeqKToLocale)
            if (EX || FAULT) return U
            if (!callable(f)) return fail("TypeError","toLocaleString is not a function")
            v=tostr(invoke(f,v,0))
            if (EX || FAULT) return U
            r=r (k>0 ? "002c" : "") str_hex(v)
        } else if (k>0) r=r "002c"
    }
    return str16(r)
}

function seq_a_pop(self,   o,len,k,v) {
    o=box(self); if (EX) return U
    len=seq_len(o); if (EX || FAULT) return U
    if (len==0) { put(o,SeqKLength,num(0),1); return U }
    k=seq_k(len-1)
    v=get(o,k)
    if (EX || FAULT) return U
    remove(o,k,1)
    if (EX || FAULT) return U
    put(o,SeqKLength,num(len-1),1)
    return (EX || FAULT) ? U : v
}

function seq_a_push(self,argc,base,   o,len,i) {
    o=box(self); if (EX) return U
    len=seq_len(o); if (EX || FAULT) return U
    if (len+argc>SeqMax) return fail("TypeError","array too long")
    for (i=1;i<=argc;i++) {
        put(o,seq_k(len),S[base+i],1); len++
        if (EX || FAULT) return U
    }
    put(o,SeqKLength,num(len),1)
    return (EX || FAULT) ? U : num(len)
}

function seq_a_shift(self,   o,len,first,k,from,to) {
    o=box(self); if (EX) return U
    len=seq_len(o); if (EX || FAULT) return U
    if (len==0) { put(o,SeqKLength,num(0),1); return U }
    first=get(o,SeqKZero)
    if (EX || FAULT) return U
    for (k=1;k<len;k++) {
        from=seq_k(k); to=seq_k(k-1)
        if (has(o,from)) put(o,to,get(o,from),1)
        else if (!EX && !FAULT) remove(o,to,1)
        if (EX || FAULT) return U
    }
    remove(o,seq_k(len-1),1)
    if (EX || FAULT) return U
    put(o,SeqKLength,num(len-1),1)
    return (EX || FAULT) ? U : first
}

function seq_a_unshift(self,argc,base,   o,len,k,from,to,j,v) {
    o=box(self); if (EX) return U
    len=seq_len(o); if (EX || FAULT) return U
    if (argc>0) {
        if (len+argc>SeqMax) return fail("TypeError","array too long")
        for (k=len;k>0;k--) {
            from=seq_k(k-1); to=seq_k(k+argc-1)
            if (has(o,from)) {
                v=get(o,from)
                if (!EX && !FAULT) put(o,to,v,1)
            } else if (!EX && !FAULT) remove(o,to,1)
            if (EX || FAULT) return U
        }
        for (j=1;j<=argc;j++) {
            put(o,seq_k(j-1),S[base+j],1)
            if (EX || FAULT) return U
        }
    }
    put(o,SeqKLength,num(len+argc),1)
    return (EX || FAULT) ? U : num(len+argc)
}

function seq_a_reverse(self,   o,len,mid,lo,hi,lk,hk,lex,hex_,lv,hv) {
    o=box(self); if (EX) return U
    len=seq_len(o); if (EX || FAULT) return U
    mid=int(len/2)
    for (lo=0;lo!=mid;lo++) {
        hi=len-lo-1; lk=seq_k(lo); hk=seq_k(hi)
        lex=has(o,lk); if (EX || FAULT) return U
        if (lex) { lv=get(o,lk); if (EX || FAULT) return U }
        hex_=has(o,hk); if (EX || FAULT) return U
        if (hex_) { hv=get(o,hk); if (EX || FAULT) return U }
        if (lex && hex_) { put(o,lk,hv,1); if (!EX && !FAULT) put(o,hk,lv,1) }
        else if (!lex && hex_) { put(o,lk,hv,1); if (!EX && !FAULT) remove(o,hk,1) }
        else if (lex && !hex_) { remove(o,lk,1); if (!EX && !FAULT) put(o,hk,lv,1) }
        if (EX || FAULT) return U
    }
    return o
}

function seq_a_slice(self,argc,base,   o,len,k,final,count,r,n,pk) {
    o=box(self); if (EX) return U
    len=seq_len(o); if (EX || FAULT) return U
    k=seq_rel(arg(base,argc,1),len)
    final=(arg(base,argc,2)==U) ? len : seq_rel(arg(base,argc,2),len)
    if (EX || FAULT) return U
    count=seq_max(final-k,0)
    r=seq_species(o,count); if (EX || FAULT) return U
    n=0
    for (;k<final;k++) {
        pk=seq_k(k)
        if (has(o,pk)) {
            seq_cdp(r,seq_k(n),get(o,pk))
        }
        if (EX || FAULT) return U
        n++
    }
    put(r,SeqKLength,num(n),1)
    return (EX || FAULT) ? U : r
}

function seq_a_splice(self,argc,base,   o,len,start,ins,del,dc,r,k,from,to,fk,tk,i) {
    o=box(self); if (EX) return U
    len=seq_len(o); if (EX || FAULT) return U
    start=seq_rel(arg(base,argc,1),len)
    if (EX || FAULT) return U
    if (argc==0) { ins=0; del=0 }
    else if (argc==1) { ins=0; del=len-start }
    else {
        ins=argc-2
        dc=seq_int(S[base+2]); if (EX || FAULT) return U
        del=seq_min(seq_max(dc,0),len-start)
    }
    if (len+ins-del>SeqMax) return fail("TypeError","array too long")
    r=seq_species(o,del); if (EX || FAULT) return U
    for (k=0;k<del;k++) {
        from=seq_k(start+k)
        if (has(o,from)) seq_cdp(r,seq_k(k),get(o,from))
        if (EX || FAULT) return U
    }
    put(r,SeqKLength,num(del),1)
    if (EX || FAULT) return U
    if (ins<del) {
        for (k=start;k<len-del;k++) {
            fk=seq_k(k+del); tk=seq_k(k+ins)
            if (has(o,fk)) put(o,tk,get(o,fk),1)
            else if (!EX && !FAULT) remove(o,tk,1)
            if (EX || FAULT) return U
        }
        for (k=len;k>len-del+ins;k--) {
            remove(o,seq_k(k-1),1)
            if (EX || FAULT) return U
        }
    } else if (ins>del) {
        for (k=len-del;k>start;k--) {
            fk=seq_k(k+del-1); tk=seq_k(k+ins-1)
            if (has(o,fk)) put(o,tk,get(o,fk),1)
            else if (!EX && !FAULT) remove(o,tk,1)
            if (EX || FAULT) return U
        }
    }
    for (i=0;i<ins;i++) {
        put(o,seq_k(start+i),S[base+3+i],1)
        if (EX || FAULT) return U
    }
    put(o,SeqKLength,num(len-del+ins),1)
    return (EX || FAULT) ? U : r
}

function seq_a_reduce(self,argc,base,right,   o,len,f,k,acc,have,pk,v,step,end) {
    o=box(self); if (EX) return U
    len=seq_len(o); if (EX || FAULT) return U
    f=arg(base,argc,1)
    if (!seq_callback(f)) return U
    k=right ? len-1 : 0; step=right ? -1 : 1; end=right ? -1 : len
    have=(argc>=2)
    if (have) acc=S[base+2]
    else {
        for (;k!=end && !have;k+=step) {
            pk=seq_k(k)
            if (has(o,pk)) { acc=get(o,pk); have=1 }
            if (EX || FAULT) return U
        }
        if (!have) return fail("TypeError","reduce of empty array with no initial value")
    }
    for (;k!=end;k+=step) {
        pk=seq_k(k)
        if (has(o,pk)) {
            v=get(o,pk)
            if (EX || FAULT) return U
            acc=invoke(f,U,4,acc,v,num(k),o)
        }
        if (EX || FAULT) return U
    }
    return acc
}

# Stable merge sort of the permutation idx[1..n]; ordering by cmp function (or
# by UTF-16 code unit order of strs[] when cmp is 0).  Sets EX on abrupt exit.
function seq_msort(n,idx,vals,strs,cmp,   tmp,w,lo,mid,hi,i,j,k,r,x,y) {
    for (w=1;w<n;w*=2) {
        for (lo=1;lo<=n;lo+=2*w) {
            mid=lo+w-1
            if (mid>=n) break
            hi=seq_min(lo+2*w-1,n)
            i=lo; j=mid+1; k=lo
            while (i<=mid && j<=hi) {
                x=idx[i]; y=idx[j]
                if (cmp) {
                    r=invoke(cmp,U,2,vals[x],vals[y])
                    if (EX || FAULT) return
                    r=tonum(r)
                    if (EX || FAULT) return
                    r=(seq_sign(r)<=0)
                } else r=((strs[x] "")<=(strs[y] ""))
                if (r) tmp[k++]=idx[i++]
                else tmp[k++]=idx[j++]
            }
            while (i<=mid) tmp[k++]=idx[i++]
            while (j<=hi) tmp[k++]=idx[j++]
            for (k=lo;k<=hi;k++) idx[k]=tmp[k]
        }
    }
}

# Sort vals[1..n] (no undefined entries) into sorted[1..n].
function seq_sortvals(n,vals,sorted,cmp,   idx,strs,i,v) {
    for (i=1;i<=n;i++) {
        idx[i]=i
        if (!cmp) {
            strs[i]=str_hex(tostr(vals[i]))
            if (EX || FAULT) return
        }
    }
    seq_msort(n,idx,vals,strs,cmp)
    if (EX || FAULT) return
    for (i=1;i<=n;i++) sorted[i]=vals[idx[i]]
}

function seq_a_sort(self,argc,base,   cmp,o,len,k,pk,v,n,vals,sorted,undef,i,j) {
    cmp=arg(base,argc,1)
    if (cmp!=U && !callable(cmp)) return fail("TypeError","comparator must be a function")
    if (cmp==U) cmp=0
    o=box(self); if (EX) return U
    len=seq_len(o); if (EX || FAULT) return U
    if (len<2) return o
    n=0; undef=0
    for (k=0;k<len;k++) {
        pk=seq_k(k)
        if (has(o,pk)) {
            v=get(o,pk)
            if (EX || FAULT) return U
            if (v==U) undef++
            else vals[++n]=v
        } else if (EX || FAULT) return U
    }
    seq_sortvals(n,vals,sorted,cmp)
    if (EX || FAULT) return U
    j=0
    for (i=1;i<=n;i++) {
        put(o,seq_k(j),sorted[i],1); j++
        if (EX || FAULT) return U
    }
    for (i=0;i<undef;i++) {
        put(o,seq_k(j),U,1); j++
        if (EX || FAULT) return U
    }
    for (;j<len;j++) {
        remove(o,seq_k(j),1)
        if (EX || FAULT) return U
    }
    return o
}

function seq_a_tosorted(self,argc,base,   cmp,o,len,k,v,n,vals,sorted,undef,r,i,j) {
    cmp=arg(base,argc,1)
    if (cmp!=U && !callable(cmp)) return fail("TypeError","comparator must be a function")
    if (cmp==U) cmp=0
    o=box(self); if (EX) return U
    len=seq_len(o); if (EX || FAULT) return U
    r=seq_arraycreate(len); if (EX || FAULT) return U
    n=0; undef=0
    for (k=0;k<len;k++) {
        v=get(o,seq_k(k))
        if (EX || FAULT) return U
        if (v==U) undef++
        else vals[++n]=v
    }
    seq_sortvals(n,vals,sorted,cmp)
    if (EX || FAULT) return U
    j=0
    for (i=1;i<=n;i++) { seq_cdp(r,seq_k(j),sorted[i]); j++; if (EX || FAULT) return U }
    for (i=0;i<undef;i++) { seq_cdp(r,seq_k(j),U); j++; if (EX || FAULT) return U }
    return r
}

function seq_a_toreversed(self,   o,len,r,k,v) {
    o=box(self); if (EX) return U
    len=seq_len(o); if (EX || FAULT) return U
    r=seq_arraycreate(len); if (EX || FAULT) return U
    for (k=0;k<len;k++) {
        v=get(o,seq_k(len-k-1))
        if (EX || FAULT) return U
        seq_cdp(r,seq_k(k),v)
        if (EX || FAULT) return U
    }
    return r
}

function seq_a_tospliced(self,argc,base,   o,len,start,ins,skip,dc,newlen,r,i,k,v) {
    o=box(self); if (EX) return U
    len=seq_len(o); if (EX || FAULT) return U
    start=seq_rel(arg(base,argc,1),len)
    if (EX || FAULT) return U
    if (argc==0) { ins=0; skip=0 }
    else if (argc==1) { ins=0; skip=len-start }
    else {
        ins=argc-2
        dc=seq_int(S[base+2]); if (EX || FAULT) return U
        skip=seq_min(seq_max(dc,0),len-start)
    }
    newlen=len+ins-skip
    if (newlen>SeqMax) return fail("TypeError","array too long")
    r=seq_arraycreate(newlen); if (EX || FAULT) return U
    i=0
    for (;i<start;i++) {
        v=get(o,seq_k(i))
        if (EX || FAULT) return U
        seq_cdp(r,seq_k(i),v)
        if (EX || FAULT) return U
    }
    for (k=0;k<ins;k++) {
        seq_cdp(r,seq_k(i),S[base+3+k]); i++
        if (EX || FAULT) return U
    }
    for (k=start+skip;i<newlen;k++) {
        v=get(o,seq_k(k))
        if (EX || FAULT) return U
        seq_cdp(r,seq_k(i),v); i++
        if (EX || FAULT) return U
    }
    return r
}

function seq_a_with(self,argc,base,   o,len,rel,act,r,k,v) {
    o=box(self); if (EX) return U
    len=seq_len(o)
    rel=seq_int(arg(base,argc,1))
    if (EX || FAULT) return U
    act=rel>=0 ? rel : len+rel
    if (act>=len || act<0) return fail("RangeError","index out of range")
    r=seq_arraycreate(len); if (EX || FAULT) return U
    for (k=0;k<len;k++) {
        if (k==act) v=arg(base,argc,2)
        else { v=get(o,seq_k(k)); if (EX || FAULT) return U }
        seq_cdp(r,seq_k(k),v)
        if (EX || FAULT) return U
    }
    return r
}

# ---------------------------------------------------------------------------
# Array iterators
# ---------------------------------------------------------------------------
function seq_a_iter(self,m,   o) {
    o=box(self); if (EX) return U
    return array_iterator(o,m)
}

function array_iterator(o,m,   it) {
    it=obj(I[R,"ArrayIteratorPrototype"],"Array Iterator")
    SeqIT[it]=o; SeqII[it]=0; SeqIK[it]=m
    return it
}

function seq_ai_next(self,   o,i,len,m,v,pair) {
    if (!isobj(self) || Kind[self]!="Array Iterator") return fail("TypeError","incompatible receiver")
    o=SeqIT[self]
    if (o=="") return seq_iterres(U,1)
    i=SeqII[self]; m=SeqIK[self]
    if (ta_is(o)) {
        if (ta_oob(o)) return fail("TypeError","typed array is detached or out of bounds")
        len=ta_length(o)
    } else {
        len=seq_len(o)
        if (EX || FAULT) return U
    }
    if (i>=len) { SeqIT[self]=""; return seq_iterres(U,1) }
    SeqII[self]=i+1
    if (m=="keys") return seq_iterres(num(i),0)
    v=get(o,seq_k(i))
    if (EX || FAULT) return U
    if (m=="values") return seq_iterres(v,0)
    pair=array(); append(pair,num(i)); append(pair,v)
    return seq_iterres(pair,0)
}

# ---------------------------------------------------------------------------
# String helpers
# ---------------------------------------------------------------------------
# Value of the code unit at zero-based index i of hex string h.
function seq_u(h,i,   x) {
    x=substr(h,4*i+1,4)
    if (!(x in SeqUnit)) SeqUnit[x]=hexnum(x)
    return SeqUnit[x]
}

# Code point at index i (< n); the unit count consumed is left in SeqCPN.
function seq_cpat(h,i,n,   u,v) {
    u=seq_u(h,i); SeqCPN=1
    if (u>=55296 && u<56320 && i+1<n) {
        v=seq_u(h,i+1)
        if (v>=56320 && v<57344) { SeqCPN=2; return (u-55296)*1024+(v-56320)+65536 }
    }
    return u
}

function seq_cpenc(cp) {
    if (cp<65536) return sprintf("%04x",cp)
    cp-=65536
    return sprintf("%04x%04x",55296+int(cp/1024),56320+cp%1024)
}

# RequireObjectCoercible(this) then ToString; returns the string id or U with EX.
function seq_this(self) {
    if (self==U || self==NIL) return fail("TypeError","String.prototype method called on null or undefined")
    return tostr(self)
}

function seq_substr(id,from,to,   h) {
    if (from<=0 && to>=str_len(id)) return id
    if (to<=from) return str("")
    return str16(substr(str_hex(id),4*from+1,4*(to-from)))
}

function seq_isascii(h,   i,n) {
    n=length(h)
    for (i=1;i<=n;i+=4) if (substr(h,i,2)!="00" || substr(h,i+2,1)>"7") return 0
    return 1
}

function seq_isregexp(v,   m) {
    if (!isobj(v)) return 0
    m=get(v,W["match"])
    if (EX || FAULT) return 0
    if (m!=U) return truth(m)
    return Kind[v]=="RegExp"
}

# StringIndexOf: first unit index >= from where sh occurs in h, or -1.
function seq_find(h,sh,from,   n,sn,p,i,q) {
    n=length(h)/4; sn=length(sh)/4
    if (sn==0) return from<=n ? from : -1
    if (from+sn>n) return -1
    p=4*from
    for (;;) {
        i=index(substr(h,p+1),sh)
        if (i==0) return -1
        q=p+i-1
        if (q%4==0) return q/4
        p=q+1
    }
}

# ---------------------------------------------------------------------------
# String.prototype
# ---------------------------------------------------------------------------
function seq_s_charat(self,argc,base,   s,p,n) {
    s=seq_this(self); if (EX) return U
    p=seq_int(arg(base,argc,1)); if (EX || FAULT) return U
    n=str_len(s)
    if (p<0 || p>=n) return str("")
    return seq_substr(s,p,p+1)
}

function seq_s_charcodeat(self,argc,base,   s,p,n) {
    s=seq_this(self); if (EX) return U
    p=seq_int(arg(base,argc,1)); if (EX || FAULT) return U
    n=str_len(s)
    if (p<0 || p>=n) return NAN
    return num(seq_u(str_hex(s),p))
}

function seq_s_codepointat(self,argc,base,   s,p,n) {
    s=seq_this(self); if (EX) return U
    p=seq_int(arg(base,argc,1)); if (EX || FAULT) return U
    n=str_len(s)
    if (p<0 || p>=n) return U
    return num(seq_cpat(str_hex(s),p,n))
}

function seq_s_at(self,argc,base,   s,p,n) {
    s=seq_this(self); if (EX) return U
    p=seq_int(arg(base,argc,1)); if (EX || FAULT) return U
    n=str_len(s)
    if (p<0) p+=n
    if (p<0 || p>=n) return U
    return seq_substr(s,p,p+1)
}

function seq_s_concat(self,argc,base,   s,r,i,v) {
    s=seq_this(self); if (EX) return U
    r=H[s]
    for (i=1;i<=argc;i++) {
        v=tostr(S[base+i])
        if (EX || FAULT) return U
        r=r str_hex(v)
    }
    return str16(r)
}

function seq_s_indexof(self,argc,base,   s,x,p,n) {
    s=seq_this(self); if (EX) return U
    x=tostr(arg(base,argc,1)); if (EX || FAULT) return U
    p=seq_int(arg(base,argc,2)); if (EX || FAULT) return U
    n=str_len(s)
    p=seq_min(seq_max(p,0),n)
    return num(seq_find(str_hex(s),str_hex(x),p))
}

function seq_s_lastindexof(self,argc,base,   s,x,v,p,n,sn,i,sh,h) {
    s=seq_this(self); if (EX) return U
    x=tostr(arg(base,argc,1)); if (EX || FAULT) return U
    v=tonum(arg(base,argc,2)); if (EX || FAULT) return U
    h=str_hex(s); sh=str_hex(x)
    n=length(h)/4; sn=length(sh)/4
    if (same(v,NAN) || same(v,PINF)) p=n
    else { p=seq_int(v); p=seq_min(seq_max(p,0),n) }
    i=seq_min(p,n-sn)
    for (;i>=0;i--) if (substr(h,4*i+1,4*sn)==sh) return num(i)
    return num(-1)
}

function seq_s_contains(self,argc,base,m,   s,x,p,n,sn,e,st,h) {
    s=seq_this(self); if (EX) return U
    x=arg(base,argc,1)
    if (seq_isregexp(x)) return fail("TypeError","first argument must not be a regular expression")
    if (EX || FAULT) return U
    x=tostr(x); if (EX || FAULT) return U
    h=str_hex(s); n=length(h)/4; sn=str_len(x)
    if (m=="endsWith") {
        e=(arg(base,argc,2)==U) ? n : seq_min(seq_max(seq_int(arg(base,argc,2)),0),n)
        if (EX || FAULT) return U
        st=e-sn
        if (st<0) return FALSE
        return bool(substr(h,4*st+1,4*sn)==str_hex(x))
    }
    p=seq_min(seq_max(seq_int(arg(base,argc,2)),0),n)
    if (EX || FAULT) return U
    if (m=="includes") return bool(seq_find(h,str_hex(x),p)>=0)
    if (p+sn>n) return FALSE
    return bool(substr(h,4*p+1,4*sn)==str_hex(x))
}

function seq_s_slice(self,argc,base,   s,n,from,to) {
    s=seq_this(self); if (EX) return U
    n=str_len(s)
    from=seq_rel(arg(base,argc,1),n)
    to=(arg(base,argc,2)==U) ? n : seq_rel(arg(base,argc,2),n)
    if (EX || FAULT) return U
    return seq_substr(s,from,to)
}

function seq_s_substring(self,argc,base,   s,n,a,b) {
    s=seq_this(self); if (EX) return U
    n=str_len(s)
    a=seq_min(seq_max(seq_int(arg(base,argc,1)),0),n)
    if (EX || FAULT) return U
    b=(arg(base,argc,2)==U) ? n : seq_min(seq_max(seq_int(arg(base,argc,2)),0),n)
    if (EX || FAULT) return U
    return a<b ? seq_substr(s,a,b) : seq_substr(s,b,a)
}

function seq_s_substr(self,argc,base,   s,n,st,l,e) {
    s=seq_this(self); if (EX) return U
    n=str_len(s)
    st=seq_rel(arg(base,argc,1),n)
    if (EX || FAULT) return U
    l=(arg(base,argc,2)==U) ? n : seq_int(arg(base,argc,2))
    if (EX || FAULT) return U
    e=seq_min(st+seq_min(seq_max(l,0),n),n)
    if (st>=e) return str("")
    return seq_substr(s,st,e)
}

function seq_s_case(self,mode,   s,h,i,n,u,r,t) {
    s=seq_this(self); if (EX) return U
    h=str_hex(s); n=length(h)
    if (seq_isascii(h)) {
        for (i=1;i<=n;i+=4) {
            u=substr(h,i,4)
            if (mode=="lower") r=r ((u in SeqLoTab) ? SeqLoTab[u] : u)
            else r=r ((u in SeqUpTab) ? SeqUpTab[u] : u)
        }
        return str16(r)
    }
    r=host_request(mode "\t" h)
    if (host_error!="") return fail("Error","host case mapping failed: " host_error)
    return str16(r)
}

function seq_s_normalize(self,argc,base,   s,f,h,r) {
    s=seq_this(self); if (EX) return U
    f=arg(base,argc,1)
    if (f==U) f="NFC"
    else {
        f=text(tostr(f)); if (EX || FAULT) return U
        if (f!="NFC" && f!="NFD" && f!="NFKC" && f!="NFKD") return fail("RangeError","invalid normalization form")
    }
    h=str_hex(s)
    if (seq_isascii(h)) return s
    r=host_request("normalize\t" f "\t" h)
    if (host_error!="") return fail("Error","host normalization failed: " host_error)
    return str16(r)
}

function seq_s_localecompare(self,argc,base,   s,t,r) {
    s=seq_this(self); if (EX) return U
    t=tostr(arg(base,argc,1)); if (EX || FAULT) return U
    if (s==t) return num(0)
    r=host_request("collate\t" str_hex(s) "\t" str_hex(t))
    if (host_error!="") return fail("Error","host collation failed: " host_error)
    return num(r+0)
}

function seq_s_trim(self,m,   s,h,a,b,n) {
    s=seq_this(self); if (EX) return U
    h=str_hex(s); n=length(h)/4
    a=0; b=n
    if (m!="trimEnd") while (a<b && (substr(h,4*a+1,4) in SeqWS)) a++
    if (m!="trimStart") while (b>a && (substr(h,4*b-3,4) in SeqWS)) b--
    return seq_substr(s,a,b)
}

function seq_s_pad(self,argc,base,atstart,   s,max,f,n,fl,fh,pad,k) {
    s=seq_this(self); if (EX) return U
    max=seq_int(arg(base,argc,1)); if (EX || FAULT) return U
    n=str_len(s)
    if (max<=n) return s
    f=arg(base,argc,2)
    fh=(f==U) ? "0020" : str_hex(tostr(f))
    if (EX || FAULT) return U
    if (fh=="") return s
    fl=max-n
    if (fl>1073741824) return fail("RangeError","invalid string length")
    k=length(fh)/4
    pad=fh
    while (length(pad)/4<fl) pad=pad pad
    pad=substr(pad,1,4*fl)
    return str16(atstart ? pad str_hex(s) : str_hex(s) pad)
}

function seq_s_repeat(self,argc,base,   s,c,n,h,r,total) {
    s=seq_this(self); if (EX) return U
    c=seq_int(arg(base,argc,1)); if (EX || FAULT) return U
    if (c<0 || c>=1e300) return fail("RangeError","invalid count")
    h=str_hex(s)
    if (c==0 || h=="") return str("")
    if (c*length(h)/4>1073741824) return fail("RangeError","invalid string length")
    n=c; r=""
    while (n>0) {
        if (n%2==1) r=r h
        n=int(n/2)
        if (n>0) h=h h
    }
    return str16(r)
}

function seq_s_wellformed(self,fix,   s,h,n,i,u,v,r,ok) {
    s=seq_this(self); if (EX) return U
    h=str_hex(s)
    if (h !~ /d[89a-f][0-9a-f][0-9a-f]/) return fix ? s : TRUE
    n=length(h)/4; ok=1
    for (i=0;i<n;i++) {
        u=seq_u(h,i)
        if (u>=55296 && u<56320 && i+1<n && seq_u(h,i+1)>=56320 && seq_u(h,i+1)<57344) {
            r=r substr(h,4*i+1,8); i++
        } else if (u>=55296 && u<57344) {
            ok=0; r=r "fffd"
        } else r=r substr(h,4*i+1,4)
    }
    if (!fix) return bool(ok)
    return ok ? s : str16(r)
}

function seq_s_iter(self,   s,it) {
    s=seq_this(self); if (EX) return U
    it=obj(I[R,"StringIteratorPrototype"],"String Iterator")
    SeqST[it]=s; SeqSP[it]=0
    return it
}

function seq_si_next(self,   s,p,n,cp) {
    if (!isobj(self) || Kind[self]!="String Iterator") return fail("TypeError","incompatible receiver")
    s=SeqST[self]
    if (s=="") return seq_iterres(U,1)
    p=SeqSP[self]; n=str_len(s)
    if (p>=n) { SeqST[self]=""; return seq_iterres(U,1) }
    seq_cpat(str_hex(s),p,n)
    SeqSP[self]=p+SeqCPN
    return seq_iterres(seq_substr(s,p,p+SeqCPN),0)
}

function seq_s_html(self,tag,attr,value,hasattr,   s,r,v,i,n,u,h) {
    s=seq_this(self); if (EX) return U
    r=utf16("<" tag)
    if (hasattr) {
        v=tostr(value); if (EX || FAULT) return U
        v=str_hex(v); h=""; n=length(v)/4
        for (i=0;i<n;i++) {
            u=substr(v,4*i+1,4)
            h=h (u=="0022" ? utf16("&quot;") : u)
        }
        r=r utf16(" " attr "=\"") h utf16("\"")
    }
    return str16(r utf16(">") str_hex(s) utf16("</" tag ">"))
}

function seq_s_fromcharcode(argc,base,   i,n,x,r) {
    for (i=1;i<=argc;i++) {
        n=tonum(S[base+i]); if (EX || FAULT) return U
        if (same(n,NAN) || same(n,PINF) || same(n,NINF)) x=0
        else { x=N[n]; x=x<0 ? -int(-x) : int(x); x=x%65536; if (x<0) x+=65536 }
        r=r v_hex4(x)
    }
    return str16(r)
}

# Function.prototype.apply specialization for the common dense-array form of
# String.fromCodePoint.  It preserves ToNumber ordering and falls back to the
# ordinary path for accessors, holes, proxies or very large argument lists.
function seq_apply_fromcodepoint(y,   n,k,i,v,numid,x,total,nr,start,prev) {
    n=ALen[y]
    if (n<0 || n>5000000) return 0
    for (i=0;i<n;i++) {
        k=seq_k(i)
        if (!((y,k) in Attr) || index(Attr[y,k],"a")) return 0
        SeqApplyVal[i]=Prop[y,k]
    }
    nr=0; total=0; start=-1; prev=-1
    for (i=0;i<n;i++) {
        numid=tonum(SeqApplyVal[i])
        if (EX || FAULT) return U
        if (numid==NAN || numid==PINF || numid==NINF) return fail("RangeError","invalid code point")
        x=N[numid]
        if (x<0 || x>1114111 || x!=int(x)) return fail("RangeError","invalid code point")
        if (start<0) { start=x; prev=x }
        else if (x==prev+1) prev=x
        else { v_rlo[++nr]=start; v_rhi[nr]=prev; start=x; prev=x }
        total++
    }
    if (start>=0) { v_rlo[++nr]=start; v_rhi[nr]=prev }
    return str_compact_make(nr,total)
}

function seq_s_fromcodepoint(argc,base,   i,n,x,r) {
    for (i=1;i<=argc;i++) {
        n=tonum(S[base+i]); if (EX || FAULT) return U
        if (same(n,NAN) || same(n,PINF) || same(n,NINF)) return fail("RangeError","invalid code point")
        x=same(n,NZERO) ? 0 : N[n]
        if (x<0 || x>1114111 || x!=int(x)) return fail("RangeError","invalid code point")
        r=r seq_cpenc(x)
    }
    return str16(r)
}

function seq_s_raw(argc,base,   cooked,raw,len,r,i,v) {
    cooked=box(arg(base,argc,1)); if (EX) return U
    raw=get(cooked,SeqKRaw); if (EX || FAULT) return U
    raw=box(raw); if (EX) return U
    len=seq_len(raw); if (EX || FAULT) return U
    if (len<=0) return str("")
    for (i=0;;i++) {
        v=tostr(get(raw,seq_k(i)))
        if (EX || FAULT) return U
        r=r str_hex(v)
        if (i+1>=len) return str16(r)
        if (i+1<argc) {
            v=tostr(S[base+i+2])
            if (EX || FAULT) return U
            r=r str_hex(v)
        }
    }
}
