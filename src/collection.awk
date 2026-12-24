# Collections: Map, Set, WeakMap, WeakSet, Map/Set iterators, Iterator and iterator helpers
# (map/filter/take/drop/flatMap/reduce/toArray/forEach/some/every/find, Iterator.from,
# Iterator.concat, Iterator.zip/zipKeyed, chunks/windows/join/includes, set methods,
# upsert methods, Map.groupBy).  Prefix: col.  Entry points: col_init(), col_call().
#
# Garbage collector interface (all object ids reachable from an object are enumerable):
#   col_slots(o)   number of traced slots of o (0 if o is not owned by this subsystem)
#   col_slot(o,i)  value id in slot i (1..col_slots(o)), 0 for an empty slot
#   col_weak(o)    true for WeakMap/WeakSet.  Their slots are ephemeron pairs: slot 2j-1 is
#                  the key and slot 2j its value (slot 2j is the key again for WeakSet is
#                  not stored: the value slot is 0).  The collector must not trace key
#                  slots for weak objects; trace a value slot only if its key survived.
#   col_drop(o,j)  removes entry j of a collection (call for weak entries whose key died)
# Storage: ColKey[o,j], ColVal[o,j], ColLive[o,j], ColN[o] (entries ever added), ColSize[o],
# ColIdx[o,normalizedKey] -> j.  Iterators: ColIM/ColIP/ColIT.  Helpers: ColA[h,i] i<=ColAn[h].

function col_init(   n,p,hp,wp,mp,sp,c,f) {
    ColZero=num(0)
    ColCls["Map"]=1; ColCls["Set"]=1; ColCls["WeakMap"]=1; ColCls["WeakSet"]=1
    ColCls["Iterator"]=1; ColCls["MapIterator"]=1; ColCls["SetIterator"]=1
    ColCls["IteratorHelper"]=1; ColCls["WrapForValidIterator"]=1
    c=ctor("Iterator",0)
    p=I[R,"Iterator.prototype"]
    remove(p,col_k("constructor"),0)
    accessor(p,col_k("constructor"),native("Iterator.constructorGet","get constructor",0),native("Iterator.constructorSet","set constructor",0),"c")
    accessor(p,W["toStringTag"],native("Iterator.tagGet","get [Symbol.toStringTag]",0),native("Iterator.tagSet","set [Symbol.toStringTag]",0),"c")
    define(p,W["iterator"],native("Iterator.symbolIterator","[Symbol.iterator]",0),"wc")
    if ("dispose" in W) define(p,W["dispose"],native("Iterator.symbolDispose","[Symbol.dispose]",0),"wc")
    method(c,"from","Iterator.from",1)
    method(c,"concat","Iterator.concat",0)
    method(c,"zip","Iterator.zip",1)
    method(c,"zipKeyed","Iterator.zipKeyed",1)
    method(p,"map","Iterator.map",1)
    method(p,"filter","Iterator.filter",1)
    method(p,"take","Iterator.take",1)
    method(p,"drop","Iterator.drop",1)
    method(p,"flatMap","Iterator.flatMap",1)
    method(p,"reduce","Iterator.reduce",1)
    method(p,"toArray","Iterator.toArray",0)
    method(p,"forEach","Iterator.forEach",1)
    method(p,"some","Iterator.some",1)
    method(p,"every","Iterator.every",1)
    method(p,"find","Iterator.find",1)
    method(p,"chunks","Iterator.chunks",1)
    method(p,"windows","Iterator.windows",1)
    method(p,"join","Iterator.join",1)
    method(p,"includes","Iterator.includes",1)
    hp=obj(p,"Object"); I[R,"IteratorHelper.prototype"]=hp
    method(hp,"next","IteratorHelper.next",0)
    method(hp,"return","IteratorHelper.return",0)
    define(hp,W["toStringTag"],str("Iterator Helper"),"c")
    wp=obj(p,"Object"); I[R,"WrapForValidIterator.prototype"]=wp
    method(wp,"next","WrapForValidIterator.next",0)
    method(wp,"return","WrapForValidIterator.return",0)
    mp=obj(p,"Object"); I[R,"MapIterator.prototype"]=mp
    method(mp,"next","MapIterator.next",0)
    define(mp,W["toStringTag"],str("Map Iterator"),"c")
    sp=obj(p,"Object"); I[R,"SetIterator.prototype"]=sp
    method(sp,"next","SetIterator.next",0)
    define(sp,W["toStringTag"],str("Set Iterator"),"c")

    c=ctor("Map",0); p=I[R,"Map.prototype"]
    method(c,"groupBy","Map.groupBy",2)
    accessor(c,W["species"],native("Map.species","get [Symbol.species]",0),U,"c")
    method(p,"get","Map.get",1)
    method(p,"set","Map.set",2)
    method(p,"has","Map.has",1)
    method(p,"delete","Map.delete",1)
    method(p,"clear","Map.clear",0)
    method(p,"entries","Map.entries",0)
    method(p,"forEach","Map.forEach",1)
    method(p,"keys","Map.keys",0)
    method(p,"values","Map.values",0)
    method(p,"getOrInsert","Map.getOrInsert",2)
    method(p,"getOrInsertComputed","Map.getOrInsertComputed",2)
    accessor(p,col_k("size"),native("Map.size","get size",0),U,"c")
    define(p,W["iterator"],get(p,col_k("entries")),"wc")
    define(p,W["toStringTag"],str("Map"),"c")

    c=ctor("Set",0); p=I[R,"Set.prototype"]
    accessor(c,W["species"],native("Set.species","get [Symbol.species]",0),U,"c")
    method(p,"has","Set.has",1)
    method(p,"add","Set.add",1)
    method(p,"delete","Set.delete",1)
    method(p,"clear","Set.clear",0)
    method(p,"entries","Set.entries",0)
    method(p,"forEach","Set.forEach",1)
    method(p,"values","Set.values",0)
    method(p,"union","Set.union",1)
    method(p,"intersection","Set.intersection",1)
    method(p,"difference","Set.difference",1)
    method(p,"symmetricDifference","Set.symmetricDifference",1)
    method(p,"isSubsetOf","Set.isSubsetOf",1)
    method(p,"isSupersetOf","Set.isSupersetOf",1)
    method(p,"isDisjointFrom","Set.isDisjointFrom",1)
    accessor(p,col_k("size"),native("Set.size","get size",0),U,"c")
    f=get(p,col_k("values"))
    define(p,col_k("keys"),f,"wc")
    define(p,W["iterator"],f,"wc")
    define(p,W["toStringTag"],str("Set"),"c")

    ctor("WeakMap",0); p=I[R,"WeakMap.prototype"]
    method(p,"delete","WeakMap.delete",1)
    method(p,"get","WeakMap.get",1)
    method(p,"set","WeakMap.set",2)
    method(p,"has","WeakMap.has",1)
    method(p,"getOrInsert","WeakMap.getOrInsert",2)
    method(p,"getOrInsertComputed","WeakMap.getOrInsertComputed",2)
    define(p,W["toStringTag"],str("WeakMap"),"c")

    ctor("WeakSet",0); p=I[R,"WeakSet.prototype"]
    method(p,"delete","WeakSet.delete",1)
    method(p,"has","WeakSet.has",1)
    method(p,"add","WeakSet.add",1)
    define(p,W["toStringTag"],str("WeakSet"),"c")
}

function col_call(name,self,argc,base,construct,   n,c,op,a1,a2) {
    n=index(name,".")
    c=n ? substr(name,1,n-1) : name
    if (!(c in ColCls)) return 0
    op=n ? substr(name,n+1) : ""
    a1=arg(base,argc,1); a2=arg(base,argc,2)
    if (c=="Map") return col_map(op,self,argc,base,construct,a1,a2)
    if (c=="Set") return col_set(op,self,argc,base,construct,a1,a2)
    if (c=="WeakMap") return col_weakmap(op,self,argc,base,construct,a1,a2)
    if (c=="WeakSet") return col_weakset(op,self,argc,base,construct,a1,a2)
    if (c=="Iterator") return col_iterator(op,self,argc,base,construct,a1,a2)
    if (c=="MapIterator") return col_itnext(self,"Map Iterator")
    if (c=="SetIterator") return col_itnext(self,"Set Iterator")
    if (c=="IteratorHelper") return op=="next" ? col_hnext(self) : col_hreturn(self)
    if (c=="WrapForValidIterator") return col_wrap(op,self)
    return 0
}

# ---- small utilities -------------------------------------------------------------------
function col_k(s) {
    if (!(s in ColK)) ColK[s]=str(s)
    return ColK[s]
}
function col_res(v,done,   o) {
    o=obj(I[R,"Object.prototype"],"Object")
    define(o,col_k("value"),v,"wec")
    define(o,col_k("done"),done ? TRUE : FALSE,"wec")
    return o
}
function col_callable(f) { return T[f]=="function" }
function col_length(a,   v) {
    v=get(a,col_k("length"))
    return EX || FAULT ? 0 : N[tonum(v)]+0
}
function col_this(s,kind) {
    if (isobj(s) && Kind[s]==kind) return s
    fail("TypeError","method called on incompatible receiver")
    return 0
}
function col_canon(k) {
    if (T[k]=="number" && k!=NAN && k!=PINF && k!=NINF && N[k]==0) return ColZero
    return k
}
function col_nk(k,   t) {
    t=T[k]
    if (t=="number") {
        if (k==NAN) return "nNaN"
        if (k==PINF) return "n+"
        if (k==NINF) return "n-"
        if (N[k]==0) return "n0"
        return "n" sprintf("%.17g",N[k])
    }
    if (t=="bigint") return "b" big_text(k)
    return "i" k
}
function col_canweak(k) {
    return isobj(k) || (T[k]=="symbol" && !(k in Registered))
}

# ---- entry storage -----------------------------------------------------------------------
function col_new(o,weak) {
    ColN[o]=0; ColSize[o]=0; ColWeak[o]=weak
    return o
}
function col_find(m,k,   nk) {
    nk=col_nk(k)
    return ((m,nk) in ColIdx) ? ColIdx[m,nk] : 0
}
function col_add(m,k,v,   i) {
    i=++ColN[m]
    ColKey[m,i]=k; ColVal[m,i]=v; ColLive[m,i]=1
    ColIdx[m,col_nk(k)]=i
    ColSize[m]++
    return i
}
function col_del(m,k,   i) {
    i=col_find(m,k)
    if (!i) return 0
    col_drop(m,i)
    return 1
}
function col_drop(m,i) {
    if (!ColLive[m,i]) return
    delete ColIdx[m,col_nk(ColKey[m,i])]
    ColLive[m,i]=0; ColKey[m,i]=0; ColVal[m,i]=0
    ColSize[m]--
}
function col_clear(m,   i) {
    for (i=1;i<=ColN[m];i++) col_drop(m,i)
}
function col_copy(s,r,   i) {
    for (i=1;i<=ColN[s];i++) if (ColLive[s,i]) col_add(r,ColKey[s,i],0)
}
function col_weak(o) { return ColWeak[o]+0 }
function col_slots(o,   k) {
    k=Kind[o]
    if (k=="Map" || k=="Set" || k=="WeakMap" || k=="WeakSet") return 2*ColN[o]
    if (k=="Map Iterator" || k=="Set Iterator") return 1
    if (k=="Iterator Helper") return ColAn[o]+(ColHK[o]=="zip" ? ColHC[o] : 0)
    if (k=="WrapForValidIterator") return 2
    return 0
}
function col_slot(o,i,   k,j) {
    k=Kind[o]
    if (k=="Map" || k=="Set" || k=="WeakMap" || k=="WeakSet") {
        j=int((i+1)/2)
        if (!ColLive[o,j]) return 0
        return i%2 ? ColKey[o,j] : ColVal[o,j]
    }
    if (k=="Map Iterator" || k=="Set Iterator") return ColIM[o]
    if (k=="Iterator Helper") {
        if (i<=ColAn[o]) return ColA[o,i]
        return ColHKey[o,i-ColAn[o]]
    }
    return ColA[o,i]
}

# ---- iterator protocol -------------------------------------------------------------------
function col_getmethod(o,key,   f) {
    if (o==U || o==NIL) { fail("TypeError","cannot read property of null or undefined"); return 0 }
    f=get(o,key)
    if (EX || FAULT) return 0
    if (f==U || f==NIL) return 0
    if (T[f]!="function") { fail("TypeError","not a function"); return 0 }
    return f
}
# Returns iterator object; its next method is left in ColNext.
function col_getiter(o,   m,it) {
    m=col_getmethod(o,W["iterator"])
    if (EX || FAULT) return U
    if (!m) return fail("TypeError","object is not iterable")
    it=invoke(m,o,0)
    if (EX || FAULT) return U
    if (!isobj(it)) return fail("TypeError","iterator is not an object")
    ColNext=get(it,col_k("next"))
    return it
}
function col_flatten(o,allowstr,   m,it) {
    if (!isobj(o) && !(allowstr && T[o]=="string")) return fail("TypeError","value is not an object")
    m=col_getmethod(o,W["iterator"])
    if (EX || FAULT) return U
    if (!m) it=o
    else {
        it=invoke(m,o,0)
        if (EX || FAULT) return U
        if (!isobj(it)) return fail("TypeError","iterator is not an object")
    }
    ColNext=get(it,col_k("next"))
    return it
}
# IteratorStepValue (readv=1) / IteratorStep (readv=0).  ColDone=1 when finished or failed.
function col_step(it,nx,readv,   r,d,v) {
    ColDone=1
    r=invoke(nx,it,0)
    if (EX || FAULT) return U
    if (!isobj(r)) return fail("TypeError","iterator result is not an object")
    d=get(r,col_k("done"))
    if (EX || FAULT) return U
    if (truth(d)) return U
    v=readv ? get(r,col_k("value")) : U
    if (EX || FAULT) return U
    ColDone=0
    return v
}
# IteratorClose with a throw completion in flight: EX is preserved.
function col_close_throw(it,   saved,f) {
    if (FAULT) return
    saved=EX; EX=0
    f=get(it,col_k("return"))
    if (!EX && !FAULT && f!=U && f!=NIL) invoke(f,it,0)
    if (!FAULT) EX=saved
}
# IteratorClose with a normal completion: failures set EX.
function col_close(it,   f,r) {
    f=get(it,col_k("return"))
    if (EX || FAULT) return U
    if (f==U || f==NIL) return U
    if (T[f]!="function") return fail("TypeError","iterator return is not callable")
    r=invoke(f,it,0)
    if (EX || FAULT) return U
    if (!isobj(r)) return fail("TypeError","iterator return result is not an object")
    return U
}
function col_vfail(o,name,msg) {
    fail(name,msg)
    col_close_throw(o)
    return U
}

# ---- Map ---------------------------------------------------------------------------------
function col_map(op,s,argc,base,construct,a1,a2,   m,i,k,v,proto,it,adder) {
    if (op=="") {
        if (!construct) return fail("TypeError","Constructor Map requires 'new'")
        proto=ordinary_proto(construct,"Map.prototype")
        if (EX || FAULT) return U
        m=col_new(obj(proto,"Map"),0)
        if (a1==U || a1==NIL) return m
        adder=get(m,col_k("set"))
        if (EX || FAULT) return U
        if (!col_callable(adder)) return fail("TypeError","Map.prototype.set is not a function")
        return col_fill(m,a1,adder,1)
    }
    if (op=="species") return s
    if (op=="groupBy") return col_groupby(a1,a2)
    m=col_this(s,"Map")
    if (!m) return U
    if (op=="get") { i=col_find(m,a1); return i ? ColVal[m,i] : U }
    if (op=="set") {
        k=col_canon(a1); i=col_find(m,k)
        if (i) ColVal[m,i]=a2
        else col_add(m,k,a2)
        return m
    }
    if (op=="has") return col_find(m,a1) ? TRUE : FALSE
    if (op=="delete") return col_del(m,a1) ? TRUE : FALSE
    if (op=="size") return num(ColSize[m])
    if (op=="clear") { col_clear(m); return U }
    if (op=="entries") return col_mkiter(m,"key+value","MapIterator.prototype","Map Iterator")
    if (op=="keys") return col_mkiter(m,"key","MapIterator.prototype","Map Iterator")
    if (op=="values") return col_mkiter(m,"value","MapIterator.prototype","Map Iterator")
    if (op=="forEach") return col_foreach(m,a1,a2,1)
    if (op=="getOrInsert") {
        k=col_canon(a1); i=col_find(m,k)
        if (i) return ColVal[m,i]
        col_add(m,k,a2)
        return a2
    }
    if (op=="getOrInsertComputed") {
        if (!col_callable(a2)) return fail("TypeError","callback is not a function")
        k=col_canon(a1); i=col_find(m,k)
        if (i) return ColVal[m,i]
        v=invoke(a2,U,1,k)
        if (EX || FAULT) return U
        i=col_find(m,k)
        if (i) ColVal[m,i]=v
        else col_add(m,k,v)
        return v
    }
    return 0
}
# AddEntriesFromIterable (pairs=1) or the Set/WeakSet element loop (pairs=0).
function col_fill(target,iterable,adder,pairs,   it,nx,item,k,v) {
    it=col_getiter(iterable)
    if (EX || FAULT) return U
    nx=ColNext
    for (;;) {
        item=col_step(it,nx,1)
        if (EX || FAULT) return U
        if (ColDone) return target
        if (pairs) {
            if (!isobj(item)) return col_vfail(it,"TypeError","iterator value is not an entry object")
            k=get(item,col_k("0"))
            if (!EX && !FAULT) v=get(item,col_k("1"))
            if (!EX && !FAULT) invoke(adder,target,2,k,v)
        } else invoke(adder,target,1,item)
        if (EX || FAULT) { col_close_throw(it); return U }
    }
}
function col_foreach(m,cb,thisarg,withkey,   i,v) {
    if (!col_callable(cb)) return fail("TypeError","callback is not a function")
    for (i=1;i<=ColN[m];i++) {
        if (!ColLive[m,i]) continue
        v=withkey ? ColVal[m,i] : ColKey[m,i]
        invoke(cb,thisarg,3,v,ColKey[m,i],m)
        if (EX || FAULT) return U
    }
    return U
}
function col_groupby(items,cb,   it,nx,v,k,key,m,i,arr,n) {
    if (items==U || items==NIL) return fail("TypeError","items is null or undefined")
    if (!col_callable(cb)) return fail("TypeError","callback is not a function")
    m=col_new(obj(I[R,"Map.prototype"],"Map"),0)
    it=col_getiter(items)
    if (EX || FAULT) return U
    nx=ColNext
    for (k=0;;k++) {
        v=col_step(it,nx,1)
        if (EX || FAULT) return U
        if (ColDone) return m
        key=invoke(cb,U,2,v,num(k))
        if (EX || FAULT) { col_close_throw(it); return U }
        key=col_canon(key)
        i=col_find(m,key)
        if (!i) { arr=array(); i=col_add(m,key,arr) }
        append(ColVal[m,i],v)
    }
}
function col_mkiter(m,kind,protoname,k,   it) {
    it=obj(I[R,protoname],k)
    ColIM[it]=m; ColIP[it]=0; ColIT[it]=kind
    return it
}
function col_itnext(it,k,   m,i,kind,a) {
    if (!isobj(it) || Kind[it]!=k) return fail("TypeError","next called on incompatible receiver")
    m=ColIM[it]
    if (!m) return col_res(U,1)
    i=ColIP[it]
    kind=ColIT[it]
    while (i<ColN[m]) {
        i++
        if (!ColLive[m,i]) continue
        ColIP[it]=i
        if (kind=="key") return col_res(ColKey[m,i],0)
        if (kind=="value") return col_res(k=="Set Iterator" ? ColKey[m,i] : ColVal[m,i],0)
        a=array(); append(a,ColKey[m,i]); append(a,k=="Set Iterator" ? ColKey[m,i] : ColVal[m,i])
        return col_res(a,0)
    }
    ColIP[it]=i; ColIM[it]=0
    return col_res(U,1)
}

# ---- Set ---------------------------------------------------------------------------------
function col_set(op,s,argc,base,construct,a1,a2,   m,k,proto,adder) {
    if (op=="") {
        if (!construct) return fail("TypeError","Constructor Set requires 'new'")
        proto=ordinary_proto(construct,"Set.prototype")
        if (EX || FAULT) return U
        m=col_new(obj(proto,"Set"),0)
        if (a1==U || a1==NIL) return m
        adder=get(m,col_k("add"))
        if (EX || FAULT) return U
        if (!col_callable(adder)) return fail("TypeError","Set.prototype.add is not a function")
        return col_fill(m,a1,adder,0)
    }
    if (op=="species") return s
    m=col_this(s,"Set")
    if (!m) return U
    if (op=="has") return col_find(m,a1) ? TRUE : FALSE
    if (op=="add") {
        k=col_canon(a1)
        if (!col_find(m,k)) col_add(m,k,0)
        return m
    }
    if (op=="delete") return col_del(m,a1) ? TRUE : FALSE
    if (op=="size") return num(ColSize[m])
    if (op=="clear") { col_clear(m); return U }
    if (op=="values") return col_mkiter(m,"value","SetIterator.prototype","Set Iterator")
    if (op=="entries") return col_mkiter(m,"key+value","SetIterator.prototype","Set Iterator")
    if (op=="forEach") return col_foreach(m,a1,a2,0)
    return col_setop(op,m,a1)
}
# GetSetRecord: results in ColRSize/ColRHas/ColRKeys; returns 1 on success.
function col_getsetrec(o,   raw,n,h,kf) {
    if (!isobj(o)) { fail("TypeError","set-like argument is not an object"); return 0 }
    raw=get(o,col_k("size"))
    if (EX || FAULT) return 0
    n=tonum(raw)
    if (EX || FAULT) return 0
    if (n==NAN) { fail("TypeError","size is NaN"); return 0 }
    if (n==PINF) ColRSize=9e18
    else if (n==NINF) ColRSize=-1
    else ColRSize=int(N[n]+0)
    if (ColRSize<0) { fail("RangeError","size is negative"); return 0 }
    h=get(o,col_k("has"))
    if (EX || FAULT) return 0
    if (!col_callable(h)) { fail("TypeError","has is not a function"); return 0 }
    kf=get(o,col_k("keys"))
    if (EX || FAULT) return 0
    if (!col_callable(kf)) { fail("TypeError","keys is not a function"); return 0 }
    ColRHas=h; ColRKeys=kf
    return 1
}
function col_keysiter(o,kf,   it) {
    it=invoke(kf,o,0)
    if (EX || FAULT) return U
    if (!isobj(it)) return fail("TypeError","keys() result is not an object")
    ColNext=get(it,col_k("next"))
    return it
}
function col_newset() { return col_new(obj(I[R,"Set.prototype"],"Set"),0) }
function col_setop(op,s,other,   osz,ohas,okeys,it,nx,r,i,e,v,thissz,src) {
    if (op!="union" && op!="intersection" && op!="difference" && op!="symmetricDifference" && op!="isSubsetOf" && op!="isSupersetOf" && op!="isDisjointFrom") return 0
    if (!col_getsetrec(other)) return U
    osz=ColRSize; ohas=ColRHas; okeys=ColRKeys
    thissz=ColSize[s]
    if (op=="isSupersetOf" && thissz<osz) return FALSE
    if (op=="union" || op=="symmetricDifference" || op=="isSupersetOf" || (op=="intersection" && thissz>osz) || (op=="difference" && thissz>osz) || (op=="isDisjointFrom" && thissz>osz)) {
        it=col_keysiter(other,okeys)
        if (EX || FAULT) return U
        nx=ColNext
    }
    if (op=="union") {
        r=col_newset(); col_copy(s,r)
        for (;;) {
            v=col_step(it,nx,1)
            if (EX || FAULT) return U
            if (ColDone) return r
            v=col_canon(v)
            if (!col_find(r,v)) col_add(r,v,0)
        }
    }
    if (op=="symmetricDifference") {
        r=col_newset(); col_copy(s,r)
        for (;;) {
            v=col_step(it,nx,1)
            if (EX || FAULT) return U
            if (ColDone) return r
            v=col_canon(v)
            if (col_find(s,v)) col_del(r,v)
            else if (!col_find(r,v)) col_add(r,v,0)
        }
    }
    if (op=="isSupersetOf") {
        for (;;) {
            v=col_step(it,nx,1)
            if (EX || FAULT) return U
            if (ColDone) return TRUE
            if (!col_find(s,col_canon(v))) { col_close(it); return EX || FAULT ? U : FALSE }
        }
    }
    if (op=="isSubsetOf" && thissz>osz) return FALSE
    if (op=="intersection") r=col_newset()
    else if (op=="difference") { r=col_newset(); col_copy(s,r) }
    if (thissz<=osz) {
        i=0
        src=(op=="difference") ? r : s
        while (i<ColN[src]) {
            i++
            if (!ColLive[src,i]) continue
            e=ColKey[src,i]
            v=invoke(ohas,other,1,e)
            if (EX || FAULT) return U
            v=truth(v)
            if (op=="intersection") { if (v && !col_find(r,e)) col_add(r,e,0) }
            else if (op=="difference") { if (v) col_del(r,e) }
            else if (op=="isSubsetOf") { if (!v) return FALSE }
            else if (v) return FALSE
        }
        if (op=="isSubsetOf" || op=="isDisjointFrom") return TRUE
        return r
    }
    for (;;) {
        v=col_step(it,nx,1)
        if (EX || FAULT) return U
        if (ColDone) return op=="isDisjointFrom" ? TRUE : r
        v=col_canon(v)
        if (op=="intersection") { if (col_find(s,v) && !col_find(r,v)) col_add(r,v,0) }
        else if (op=="difference") col_del(r,v)
        else if (col_find(s,v)) { col_close(it); return EX || FAULT ? U : FALSE }
    }
}

# ---- WeakMap / WeakSet -------------------------------------------------------------------
function col_weakmap(op,s,argc,base,construct,a1,a2,   m,i,proto,adder,v) {
    if (op=="") {
        if (!construct) return fail("TypeError","Constructor WeakMap requires 'new'")
        proto=ordinary_proto(construct,"WeakMap.prototype")
        if (EX || FAULT) return U
        m=col_new(obj(proto,"WeakMap"),1)
        if (a1==U || a1==NIL) return m
        adder=get(m,col_k("set"))
        if (EX || FAULT) return U
        if (!col_callable(adder)) return fail("TypeError","WeakMap.prototype.set is not a function")
        return col_fill(m,a1,adder,1)
    }
    m=col_this(s,"WeakMap")
    if (!m) return U
    if (op=="get") { i=col_canweak(a1) ? col_find(m,a1) : 0; return i ? ColVal[m,i] : U }
    if (op=="has") return col_canweak(a1) && col_find(m,a1) ? TRUE : FALSE
    if (op=="delete") return col_canweak(a1) && col_del(m,a1) ? TRUE : FALSE
    if (op=="set") {
        if (!col_canweak(a1)) return fail("TypeError","invalid value used as weak map key")
        i=col_find(m,a1)
        if (i) ColVal[m,i]=a2
        else col_add(m,a1,a2)
        return m
    }
    if (op=="getOrInsert") {
        if (!col_canweak(a1)) return fail("TypeError","invalid value used as weak map key")
        i=col_find(m,a1)
        if (i) return ColVal[m,i]
        col_add(m,a1,a2)
        return a2
    }
    if (op=="getOrInsertComputed") {
        if (!col_canweak(a1)) return fail("TypeError","invalid value used as weak map key")
        if (!col_callable(a2)) return fail("TypeError","callback is not a function")
        i=col_find(m,a1)
        if (i) return ColVal[m,i]
        v=invoke(a2,U,1,a1)
        if (EX || FAULT) return U
        i=col_find(m,a1)
        if (i) ColVal[m,i]=v
        else col_add(m,a1,v)
        return v
    }
    return 0
}
function col_weakset(op,s,argc,base,construct,a1,a2,   m,proto,adder) {
    if (op=="") {
        if (!construct) return fail("TypeError","Constructor WeakSet requires 'new'")
        proto=ordinary_proto(construct,"WeakSet.prototype")
        if (EX || FAULT) return U
        m=col_new(obj(proto,"WeakSet"),1)
        if (a1==U || a1==NIL) return m
        adder=get(m,col_k("add"))
        if (EX || FAULT) return U
        if (!col_callable(adder)) return fail("TypeError","WeakSet.prototype.add is not a function")
        return col_fill(m,a1,adder,0)
    }
    m=col_this(s,"WeakSet")
    if (!m) return U
    if (op=="has") return col_canweak(a1) && col_find(m,a1) ? TRUE : FALSE
    if (op=="delete") return col_canweak(a1) && col_del(m,a1) ? TRUE : FALSE
    if (op=="add") {
        if (!col_canweak(a1)) return fail("TypeError","invalid value used in weak set")
        if (!col_find(m,a1)) col_add(m,a1,0)
        return m
    }
    return 0
}

# ---- Iterator constructor, statics and prototype methods ---------------------------------
function col_iterator(op,s,argc,base,construct,a1,a2,   proto,o,it,nx,i,v,r,acc,n,sep,lim,inf,first,sk,skipped) {
    if (op=="") {
        if (!construct || construct==I[R,"Iterator"]) return fail("TypeError","Iterator is an abstract class")
        proto=ordinary_proto(construct,"Iterator.prototype")
        if (EX || FAULT) return U
        return obj(proto,"Object")
    }
    if (op=="constructorGet") return I[R,"Iterator"]
    if (op=="tagGet") return str("Iterator")
    if (op=="constructorSet") return col_ignoreproto(s,"constructor",a1)
    if (op=="tagSet") return col_ignoreproto(s,"@@toStringTag",a1)
    if (op=="symbolIterator") return s
    if (op=="symbolDispose") {
        if (!isobj(s)) return fail("TypeError","receiver is not an object")
        r=col_getmethod(s,col_k("return"))
        if (EX || FAULT || !r) return U
        invoke(r,s,0)
        return U
    }
    if (op=="from") return col_from(a1)
    if (op=="concat") return col_concat(argc,base)
    if (op=="zip") return col_zip(0,a1,a2)
    if (op=="zipKeyed") return col_zip(1,a1,a2)
    if (!isobj(s)) return fail("TypeError","Iterator.prototype method called on non-object")
    o=s
    if (op=="map" || op=="filter" || op=="flatMap") {
        if (!col_callable(a1)) return col_vfail(o,"TypeError","callback is not a function")
        nx=get(o,col_k("next"))
        if (EX || FAULT) return U
        i=col_hnew(op,o,nx); ColA[i,3]=a1
        return i
    }
    if (op=="take" || op=="drop") {
        lim=tonum(a1)
        if (EX || FAULT) { col_close_throw(o); return U }
        if (lim==NAN) return col_vfail(o,"RangeError","limit is NaN")
        inf=0
        if (lim==PINF) inf=1
        else if (lim==NINF) return col_vfail(o,"RangeError","limit is negative")
        else {
            if (N[lim]>9007199254740991) return col_vfail(o,"RangeError","limit too large")
            lim=int(N[lim]+0)
            if (lim<0) return col_vfail(o,"RangeError","limit is negative")
        }
        nx=get(o,col_k("next"))
        if (EX || FAULT) return U
        i=col_hnew(op,o,nx)
        ColHL[i]=inf ? 0 : lim; ColHInf[i]=inf
        return i
    }
    if (op=="chunks" || op=="windows") {
        if (T[a1]!="number") return col_vfail(o,"TypeError","size is not a number")
        if (a1==NAN || a1==PINF || a1==NINF || N[a1]!=int(N[a1])) return col_vfail(o,"TypeError","size is not an integer")
        if (N[a1]<1 || N[a1]>4294967295) return col_vfail(o,"RangeError","size out of range")
        sk=0
        if (op=="windows") {
            if (a2==U) sk=0
            else if (T[a2]=="string" && text(a2)=="only-full") sk=0
            else if (T[a2]=="string" && text(a2)=="allow-partial") sk=1
            else return col_vfail(o,"TypeError","invalid undersized option")
        }
        nx=get(o,col_k("next"))
        if (EX || FAULT) return U
        i=col_hnew(op,o,nx)
        ColHL[i]=N[a1]+0; ColHM[i]=sk
        return i
    }
    if (op=="join") {
        if (a1==U) sep=str_hex(str(","))
        else {
            sep=tostr(a1)
            if (EX || FAULT) { col_close_throw(o); return U }
            sep=str_hex(sep)
        }
        nx=get(o,col_k("next"))
        if (EX || FAULT) return U
        acc=""; first=1
        for (;;) {
            v=col_step(o,nx,1)
            if (EX || FAULT) return U
            if (ColDone) return str16(acc)
            if (!first) acc=acc sep
            first=0
            if (v!=U && v!=NIL) {
                r=tostr(v)
                if (EX || FAULT) { col_close_throw(o); return U }
                acc=acc str_hex(r)
            }
        }
    }
    if (op=="includes") {
        skipped=0; sk=0; inf=0
        if (a2!=U) {
            if (T[a2]!="number") return col_vfail(o,"TypeError","skippedElements is not a number")
            if (a2==PINF) inf=1
            else if (a2==NINF) return col_vfail(o,"RangeError","skippedElements is negative")
            else if (a2==NAN || N[a2]!=int(N[a2])) return col_vfail(o,"TypeError","skippedElements is not an integer")
            else if (N[a2]<0) return col_vfail(o,"RangeError","skippedElements is negative")
            else if (N[a2]>9007199254740991) return col_vfail(o,"RangeError","skippedElements too large")
            else sk=N[a2]+0
        }
        nx=get(o,col_k("next"))
        if (EX || FAULT) return U
        n=col_nk(a1)
        for (;;) {
            v=col_step(o,nx,1)
            if (EX || FAULT) return U
            if (ColDone) return FALSE
            if (!inf && skipped>=sk) {
                if (col_nk(v)==n) { col_close(o); return EX || FAULT ? U : TRUE }
            } else skipped++
        }
    }
    if (op=="toArray") {
        nx=get(o,col_k("next"))
        if (EX || FAULT) return U
        r=array()
        for (;;) {
            v=col_step(o,nx,1)
            if (EX || FAULT) return U
            if (ColDone) return r
            append(r,v)
        }
    }
    if (op=="reduce") {
        if (!col_callable(a1)) return col_vfail(o,"TypeError","reducer is not a function")
        nx=get(o,col_k("next"))
        if (EX || FAULT) return U
        if (argc<2) {
            acc=col_step(o,nx,1)
            if (EX || FAULT) return U
            if (ColDone) return fail("TypeError","reduce of empty iterator with no initial value")
            n=1
        } else { acc=a2; n=0 }
        for (;;) {
            v=col_step(o,nx,1)
            if (EX || FAULT) return U
            if (ColDone) return acc
            acc=invoke(a1,U,3,acc,v,num(n))
            if (EX || FAULT) { col_close_throw(o); return U }
            n++
        }
    }
    if (op=="forEach" || op=="some" || op=="every" || op=="find") {
        if (!col_callable(a1)) return col_vfail(o,"TypeError","callback is not a function")
        nx=get(o,col_k("next"))
        if (EX || FAULT) return U
        for (n=0;;n++) {
            v=col_step(o,nx,1)
            if (EX || FAULT) return U
            if (ColDone) return op=="some" ? FALSE : (op=="every" ? TRUE : U)
            r=invoke(a1,U,2,v,num(n))
            if (EX || FAULT) { col_close_throw(o); return U }
            if (op=="forEach") continue
            r=truth(r)
            if (op=="some" && r) { col_close(o); return EX || FAULT ? U : TRUE }
            if (op=="every" && !r) { col_close(o); return EX || FAULT ? U : FALSE }
            if (op=="find" && r) { col_close(o); return EX || FAULT ? U : v }
        }
    }
    return 0
}
function col_ignoreproto(t,key,v,   k) {
    if (!isobj(t)) return fail("TypeError","receiver is not an object")
    if (t==I[R,"Iterator.prototype"]) return fail("TypeError","cannot assign to Iterator.prototype")
    k=key=="@@toStringTag" ? W["toStringTag"] : col_k(key)
    if (!own(t,k)) {
        if (!define(t,k,v,"wec")) return fail("TypeError","cannot define property")
    } else put(t,k,v,1)
    return U
}
function col_from(o,   it,nx,p,w) {
    it=col_flatten(o,1)
    if (EX || FAULT) return U
    nx=ColNext
    p=ob_gpo(it)
    if (EX || FAULT) return U
    while (p && p!=NIL && p!=U) {
        if (p==I[R,"Iterator.prototype"]) return it
        p=ob_gpo(p)
        if (EX || FAULT) return U
    }
    w=obj(I[R,"WrapForValidIterator.prototype"],"WrapForValidIterator")
    ColA[w,1]=it; ColA[w,2]=nx; ColAn[w]=2
    return w
}
function col_wrap(op,s,   it,f) {
    if (!isobj(s) || Kind[s]!="WrapForValidIterator") return fail("TypeError","incompatible receiver")
    it=ColA[s,1]
    if (op=="next") return invoke(ColA[s,2],it,0)
    f=col_getmethod(it,col_k("return"))
    if (EX || FAULT) return U
    if (!f) return col_res(U,1)
    return invoke(f,it,0)
}
function col_concat(argc,base,   h,i,item,m) {
    h=col_hnew("concat",0,0)
    for (i=1;i<=argc;i++) {
        item=S[base+i]
        if (!isobj(item)) return fail("TypeError","Iterator.concat argument is not an object")
        m=col_getmethod(item,W["iterator"])
        if (EX || FAULT) return U
        if (!m) return fail("TypeError","Iterator.concat argument is not iterable")
        ColA[h,5+2*i-1]=item; ColA[h,5+2*i]=m
        ColAn[h]=5+2*i
    }
    ColHC[h]=argc
    return h
}

# ---- Iterator.zip / zipKeyed -------------------------------------------------------------
function col_closeall(h,thrown,   i) {
    for (i=ColHC[h];i>=1;i--) {
        if (!ColHO[h,i]) continue
        ColHO[h,i]=0
        if (thrown) col_close_throw(ColA[h,5+3*(i-1)+1])
        else {
            col_close(ColA[h,5+3*(i-1)+1])
            if (EX || FAULT) thrown=1
        }
    }
}
function col_zipadd(h,it,nx,   n) {
    n=++ColHC[h]
    ColA[h,5+3*(n-1)+1]=it; ColA[h,5+3*(n-1)+2]=nx; ColA[h,5+3*(n-1)+3]=U
    ColAn[h]=5+3*n
    ColHO[h,n]=1; ColHX[h,n]=0
}
function col_zip(keyed,iterables,options,   mode,padopt,h,inp,nx,v,it,n,i,len,key,pit,pnx,using,klist) {
    if (!isobj(iterables)) return fail("TypeError","iterables is not an object")
    mode=U
    if (options!=U) {
        if (!isobj(options)) return fail("TypeError","options is not an object")
        mode=get(options,col_k("mode"))
        if (EX || FAULT) return U
    }
    if (mode==U) mode="shortest"
    else if (T[mode]!="string") return fail("TypeError","invalid zip mode")
    else mode=text(mode)
    if (mode!="shortest" && mode!="longest" && mode!="strict") return fail("TypeError","invalid zip mode")
    padopt=U
    if (mode=="longest") {
        padopt=get(options,col_k("padding"))
        if (EX || FAULT) return U
        if (padopt!=U && !isobj(padopt)) return fail("TypeError","padding is not an object")
    }
    h=col_hnew("zip",0,0)
    ColHM[h]=mode; ColHKeyed[h]=keyed
    if (!keyed) {
        inp=col_getiter(iterables)
        if (EX || FAULT) return U
        nx=ColNext
        for (;;) {
            v=col_step(inp,nx,1)
            if (EX || FAULT) { col_closeall(h,1); return U }
            if (ColDone) break
            it=col_flatten(v,0)
            if (EX || FAULT) { col_closeall(h,1); col_close_throw(inp); return U }
            col_zipadd(h,it,ColNext)
        }
    } else {
        klist=keys(iterables,0,1)
        if (EX || FAULT) return U
        len=col_length(klist)
        for (i=0;i<len;i++) {
            key=get(klist,col_k(i ""))
            if (EX || FAULT) { col_closeall(h,1); return U }
            if (!ob_getown(iterables,key)) {
                if (EX || FAULT) { col_closeall(h,1); return U }
                continue
            }
            if (!index(ObF,"e")) continue
            v=get(iterables,key)
            if (EX || FAULT) { col_closeall(h,1); return U }
            if (v==U) continue
            it=col_flatten(v,0)
            if (EX || FAULT) { col_closeall(h,1); return U }
            col_zipadd(h,it,ColNext)
            ColHKey[h,ColHC[h]]=key
        }
    }
    n=ColHC[h]
    if (mode=="longest" && padopt!=U) {
        if (!keyed) {
            pit=col_getiter(padopt)
            if (EX || FAULT) { col_closeall(h,1); return U }
            pnx=ColNext; using=1
            for (i=1;i<=n;i++) {
                if (using) {
                    v=col_step(pit,pnx,1)
                    if (EX || FAULT) { col_closeall(h,1); return U }
                    if (ColDone) using=0
                    else ColA[h,5+3*(i-1)+3]=v
                }
            }
            if (using) {
                col_close(pit)
                if (EX || FAULT) { col_closeall(h,1); return U }
            }
        } else {
            for (i=1;i<=n;i++) {
                v=get(padopt,ColHKey[h,i])
                if (EX || FAULT) { col_closeall(h,1); return U }
                ColA[h,5+3*(i-1)+3]=v
            }
        }
    }
    ColHOC[h]=n
    return h
}
function col_zipstep(h,   n,i,k,mode,v,res,o,a,thrown) {
    n=ColHC[h]; mode=ColHM[h]
    ColDone=1
    if (n==0) return U
    for (i=1;i<=n;i++) {
        if (ColHX[h,i]) { res[i]=ColA[h,5+3*(i-1)+3]; continue }
        v=col_step(ColA[h,5+3*(i-1)+1],ColA[h,5+3*(i-1)+2],1)
        if (EX || FAULT) { ColHO[h,i]=0; col_closeall(h,1); ColDone=1; return U }
        if (!ColDone) { res[i]=v; continue }
        ColHO[h,i]=0; ColHOC[h]--
        if (mode=="shortest") { col_closeall(h,0); ColDone=1; return U }
        if (mode=="strict") {
            if (i!=1) { fail("TypeError","zip iterators have different lengths"); col_closeall(h,1); ColDone=1; return U }
            for (k=2;k<=n;k++) {
                col_step(ColA[h,5+3*(k-1)+1],ColA[h,5+3*(k-1)+2],0)
                if (EX || FAULT) { ColHO[h,k]=0; col_closeall(h,1); ColDone=1; return U }
                if (ColDone) { ColHO[h,k]=0; ColHOC[h]-- }
                else { fail("TypeError","zip iterators have different lengths"); col_closeall(h,1); ColDone=1; return U }
            }
            ColDone=1
            return U
        }
        if (ColHOC[h]==0) { ColDone=1; return U }
        ColHX[h,i]=1
        res[i]=ColA[h,5+3*(i-1)+3]
    }
    if (ColHKeyed[h]) {
        o=obj(NIL,"Object")
        for (i=1;i<=n;i++) define(o,ColHKey[h,i],res[i],"wec")
    } else {
        o=array()
        for (i=1;i<=n;i++) append(o,res[i])
    }
    ColDone=0
    return o
}

# ---- iterator helper objects -------------------------------------------------------------
function col_hnew(kind,it,nx,   h) {
    h=obj(I[R,"IteratorHelper.prototype"],"Iterator Helper")
    ColHS[h]="start"; ColHK[h]=kind
    ColA[h,1]=it; ColA[h,2]=nx; ColA[h,3]=0; ColA[h,4]=0; ColA[h,5]=0; ColAn[h]=5
    ColHN[h]=0; ColHB[h]=0; ColHF[h]=0; ColHI[h]=0; ColHC[h]=0; ColHL[h]=0; ColHInf[h]=0
    return h
}
function col_hnext(h,   v) {
    if (!isobj(h) || Kind[h]!="Iterator Helper") return fail("TypeError","next called on incompatible receiver")
    if (ColHS[h]=="running") return fail("TypeError","generator is already running")
    if (ColHS[h]=="done") return col_res(U,1)
    ColHS[h]="running"
    v=col_hstep(h)
    if (EX || FAULT) { ColHS[h]="done"; return U }
    if (ColDone) { ColHS[h]="done"; return col_res(U,1) }
    ColHS[h]="yield"
    return col_res(v,0)
}
function col_hreturn(h,   s,k) {
    if (!isobj(h) || Kind[h]!="Iterator Helper") return fail("TypeError","return called on incompatible receiver")
    s=ColHS[h]
    if (s=="running") return fail("TypeError","generator is already running")
    if (s=="done") return col_res(U,1)
    k=ColHK[h]
    ColHS[h]=s=="start" ? "done" : "running"
    if (k=="concat") { if (s!="start") col_close(ColA[h,1]) }
    else if (k=="zip") col_closeall(h,0)
    else if (k=="flatMap" && s!="start" && ColA[h,4]) {
        col_close(ColA[h,4])
        if (EX || FAULT) col_close_throw(ColA[h,1])
        else col_close(ColA[h,1])
    } else col_close(ColA[h,1])
    ColHS[h]="done"
    if (EX || FAULT) return U
    return col_res(U,1)
}
function col_buf_array(h,   a,j) {
    a=array()
    for (j=1;j<=ColHB[h];j++) append(a,ColA[h,5+j])
    return a
}
# One generator resumption.  Returns the yielded value with ColDone=0, or ColDone=1 when the
# closure returned; EX is set when it threw.
function col_hstep(h,   k,it,nx,v,r,m,inner,j) {
    k=ColHK[h]
    it=ColA[h,1]; nx=ColA[h,2]
    if (ColHF[h]) { ColDone=1; return U }
    if (k=="map") {
        v=col_step(it,nx,1)
        if (EX || FAULT || ColDone) return U
        r=invoke(ColA[h,3],U,2,v,num(ColHN[h]))
        if (EX || FAULT) { col_close_throw(it); return U }
        ColHN[h]++; ColDone=0
        return r
    }
    if (k=="filter") {
        for (;;) {
            v=col_step(it,nx,1)
            if (EX || FAULT || ColDone) return U
            r=invoke(ColA[h,3],U,2,v,num(ColHN[h]))
            if (EX || FAULT) { col_close_throw(it); return U }
            ColHN[h]++
            if (truth(r)) { ColDone=0; return v }
        }
    }
    if (k=="take") {
        if (!ColHInf[h]) {
            if (ColHL[h]==0) { col_close(it); ColDone=1; return U }
            ColHL[h]--
        }
        return col_step(it,nx,1)
    }
    if (k=="drop") {
        while (ColHInf[h] || ColHL[h]>0) {
            if (!ColHInf[h]) ColHL[h]--
            col_step(it,nx,0)
            if (EX || FAULT || ColDone) return U
        }
        return col_step(it,nx,1)
    }
    if (k=="flatMap") {
        for (;;) {
            inner=ColA[h,4]
            if (inner) {
                v=col_step(inner,ColA[h,5],1)
                if (EX || FAULT) { col_close_throw(it); return U }
                if (!ColDone) return v
                ColA[h,4]=0
            }
            v=col_step(it,nx,1)
            if (EX || FAULT || ColDone) return U
            m=invoke(ColA[h,3],U,2,v,num(ColHN[h]))
            if (EX || FAULT) { col_close_throw(it); return U }
            ColHN[h]++
            inner=col_flatten(m,0)
            if (EX || FAULT) { col_close_throw(it); return U }
            ColA[h,4]=inner; ColA[h,5]=ColNext
        }
    }
    if (k=="chunks") {
        for (;;) {
            v=col_step(it,nx,1)
            if (EX || FAULT) return U
            if (ColDone) {
                if (ColHB[h]>0) { ColHF[h]=1; ColDone=0; return col_buf_array(h) }
                return U
            }
            ColHB[h]++; ColA[h,5+ColHB[h]]=v; ColAn[h]=5+ColHB[h]
            if (ColHB[h]==ColHL[h]) {
                r=col_buf_array(h)
                ColHB[h]=0; ColAn[h]=5
                ColDone=0
                return r
            }
        }
    }
    if (k=="windows") {
        for (;;) {
            v=col_step(it,nx,1)
            if (EX || FAULT) return U
            if (ColDone) {
                if (ColHM[h] && ColHB[h]>0 && ColHB[h]<ColHL[h]) { ColHF[h]=1; ColDone=0; return col_buf_array(h) }
                return U
            }
            if (ColHB[h]==ColHL[h]) {
                for (j=1;j<ColHB[h];j++) ColA[h,5+j]=ColA[h,5+j+1]
                ColHB[h]--
            }
            ColHB[h]++; ColA[h,5+ColHB[h]]=v; ColAn[h]=5+ColHB[h]
            if (ColHB[h]==ColHL[h]) { ColDone=0; return col_buf_array(h) }
        }
    }
    if (k=="concat") {
        for (;;) {
            if (it) {
                v=col_step(it,nx,1)
                if (EX || FAULT) return U
                if (!ColDone) return v
                ColA[h,1]=0; ColA[h,2]=0
                ColHI[h]++
            }
            if (ColHI[h]>=ColHC[h]) { ColDone=1; return U }
            j=ColHI[h]+1
            it=invoke(ColA[h,5+2*j],ColA[h,5+2*j-1],0)
            if (EX || FAULT) return U
            if (!isobj(it)) return fail("TypeError","iterator is not an object")
            nx=get(it,col_k("next"))
            if (EX || FAULT) return U
            ColA[h,1]=it; ColA[h,2]=nx
        }
    }
    if (k=="zip") return col_zipstep(h)
    return unsupported("iterator helper " k)
}
