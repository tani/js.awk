# parse.awk -- JS parser + bytecode compiler.  Entry: js_parse(source, goal, realm).
#
# goal: "script" | "module" | "eval[ strict][ fn][ method][ ctor][ field]"
#       (direct eval context flags: inherited strictness, new.target allowed,
#        super.prop allowed, super() allowed, class-field initializer).
#       Indirect eval is plain "eval".  js_parse_function(kind, params, body, realm)
#       builds new Function()/GeneratorFunction/... units (kind: "", "generator",
#       "async", "asyncgenerator").  Both return unit id, or 0 with EX set (SyntaxError).
#
# ------------------------------------------------------------------ OPCODES
# Stack top is on the right.  Op[pc], A[pc], B[pc], Line[pc].  "ref" = lazy
# reference cell (single stack slot).  Absolute pcs for jumps.
#
# Contract ops: PUSH a=valueId | NAME a | THIS | PROP | GET | SET | INIT a |
#   UPDATE a=+1/-1 b=postfix | DELETE | TYPEOF | DUP | POP | SWAP |
#   UNARY a=op(- + ! ~ void) | BINARY a=op(+ - * / % ** & | ^ << >> >>> == != ===
#   !== < > <= >= instanceof in) | JMP/JF/JT/JNULL a=pc (JF/JT/JNULL pop;
#   JNULL jumps if null OR undefined) | FUNC a=unit | CALL/NEW a=argc |
#   RET | THROW | END | TRY a=catchPC b=finallyPC (0 if absent) | ENDTRY |
#   OBJECT | ARRAY | FIELD | APPEND | HOLE | AWAIT | REGEXP a=src b=flags |
#   SCOPE | UNSCOPE
#   CALL b: bit0 (1) = callee is the bare identifier `eval` (direct eval candidate;
#           eval context flags come from Unit metadata of the calling unit);
#           bit1 (2) = proper tail call position (strict code only).
#   FIELD b=1: key/value pair came from syntactic anonymous function/class definition
#           with a computed key: SetFunctionName(value, key).  (Non computed names are
#           pre-set in Fname[unit].)
#   HOLE: array at TOS, length += 1 (elision).
#   CATCH a=name: SCOPE; declare a (let); INIT a from the exception on stack.
#           Optional/pattern catch binding: compiler emits POP / SCOPE+LET+pattern.
#   JMP/JF/... targets are absolute pcs.
#
# New ops (stack effect):
#   PICK a        copy S[top-a] to top (PICK 0 == DUP)
#   TOSTR         v -> ToString(v)           (templates; Symbol throws)
#   TOKEY         v -> ToPropertyKey(v)      (computed keys in literals/classes)
#   JNUND a       v -> (pop) ; jump if v !== undefined       (default values)
#   JNNULL a      v -> (pop) ; jump if v is neither null nor undefined
#   OPT a         TOS is value or ref.  Value (ref resolved ONCE; ref keeps cached
#                 value so later GET/CALL does not re-evaluate) nullish => pop TOS and
#                 jump a; else leave TOS (ref or value) unchanged.  (optional chaining)
#   CALLA/NEWA    callee, argsArray -> result   (spread calls; b flags like CALL)
#   SPREAD        array, iterable -> array      (append all iterated values)
#   SPREADOBJ     obj, src -> obj               (CopyDataProperties, enumerable)
#   PROTO         obj, v -> obj                 (`__proto__: v` literal form)
#   OMETH a=g|s|m obj, key, fn -> obj           (object literal method/get/set; sets
#                 HomeObject=obj, SetFunctionName(fn,key,prefix get/set), enumerable)
#   ARG a         push arguments[a] (undefined if absent)
#   REST a        push new array of arguments[a..]
#   ARGS          push new array of all actual arguments (no iteration protocol use)
#   BODYSCOPE     Only emitted when ParamExprs[u]: instantiate Decls[u] in a fresh
#                 var scope on top of the parameter scope; var names equal to a
#                 parameter name start with that parameter's value.
#   GENSTART      generators: end of param prologue; create the generator object,
#                 suspend, return it to the caller.
#   YIELD         v -> sent value   (async generators: compiler emits AWAIT first)
#   YIELDSTAR     rec, received -> result; self re-executing delegation step (sync and
#                 async per GETITER kind); see below.
#   NEWTARGET | IMPORTMETA | NORMAL (push normal completion record for FINALLY)
#   IMPORT a=phase("" "defer" "source") b=1 if options arg:  spec[,opts] -> promise
#   LET a | CONST a | VAR a   declare binding in innermost scope (let/const in TDZ;
#                 VAR = initialised undefined, no-op if exists in that scope)
#   RENEW         replace innermost scope by a copy (per-iteration let bindings)
#   WITH          obj -> (pushes object environment scope; UNSCOPE pops)
#   FCOPY a       Annex B.3.3: read binding a in innermost scope, store into the var
#                 scope binding a; silently skipped when no such var binding.
#   SETCV         v -> (completion value register = v)       GETCV -> v
#                 END of script/eval units returns the completion value register.
#   TEMPLATE a    push cached template object for site a (Tpl* tables below)
#   RTCHK         TOS must be object-coercible else TypeError (keeps value)
#   OBJREST       src, keysArray -> restObject
#   GETITER a     iterable -> iterator record (a=1 async iterator)
#   ITERSTEP a    rec at S[top-a]; push next value, or undefined (marking done)
#   ITERREST a    rec at S[top-a]; push array of remaining values
#   ITERNEXT a=pc for-of: rec at TOS; next value pushed, or (done) jump a, rec stays
#   ITERCLOSE     rec -> ; if not done: IteratorClose (normal completion)
#   ITERFIN       rec, completionRecord -> completionRecord; closes iterator if not done:
#                 throw completion suppresses errors, return completion propagates
#   FINALLY       pops completion record, resumes: normal=continue, throw, return
#   ITERCALL/ITERRES a=pc   for-await (see below)
#   FORIN         obj -> keyIterator;   FORINNEXT a=pc: push next key, or jump a
#                 (keyIterator stays on stack; compiler POPs it)
#   CLASS a=ctorUnit b=hasHeritage: [heritage] -> F, proto   (F=constructor function)
#   PRIVDECL a    declare private name a in the class private env
#   PRIVKEY a     push private-name value (for PROP / FIELDDEF key)
#   PRIVIN a      obj -> bool   (#a in obj)
#   METHOD a=m|g|s b=static:  F,proto,key,fn -> F,proto   (home object=target, non-enumerable)
#   PRIVMETH a=name b="m|g|s" with optional leading "s" for static: F,proto,fn -> F,proto
#   FIELDDEF a=field|block b=static: F,proto,key,fn -> F,proto  (key U for block; fn is the
#                 initializer / static-block unit closure, home object = target)
#   STATICINIT    F,proto -> F   run static fields / blocks in order (after class
#                 binding initialised)
#   SUPERCALL a=argc | SUPERCALLA (args array) | SUPERPROP key -> ref
#
# ------------------------------------------------------------------ UNIT TABLES
# Start Strict Fname Params Param[u,i] Async Arrow Generator Decls Dname Dkind Dunit (contract)
# Dkind: var let const function fvar (Annex B function-in-block var, optional, created
#   only if not conflicting; FCOPY skips if missing).  class declarations are let.
# Kind[u]: script module eval function arrow method get set class derived field static
# Length[u] (function .length), Simple[u] (simple parameter list), ParamExprs[u],
# PNames[u]/PName[u,i] (all bound parameter names, when !Simple: create as TDZ),
# SelfBind[u] (named function expression: own-name immutable binding),
# UsesArgs[u], UsesEval[u] (direct eval inside, incl nested arrows), UsesThis[u],
# DefaultCtor[u] (synthesised class constructor; derived passes args through),
# SrcId[u] SrcPos[u] SrcLen[u] + js_source(u) -> raw source text (Function.prototype.toString)
# Module: Imports[u] Spec Imported Local ImportType (contract) + ImportPhase[u,i]
#   ("" | defer | source); Exports[u] Exported[u,i] ELocal[u,i] ESpec[u,i] (re-export
#   module specifier or "") EImported[u,i] ("*" for export * [as ns] from) EType[u,i];
#   Reqs[u] ReqSpec[u,i] ReqType[u,i] ReqPhase[u,i] ordered unique module requests;
#   HasTLA[u].  `export default expr` binds local "*default*".
# Templates: Tpl[site] count, TplCooked[site,i] value id (U if invalid escape),
#   TplRaw[site,i] value id.

# ==================================================================== PARSER
# Pass 1 builds an AST in flat arrays PS_* (reset on every js_parse) while
# checking early errors; pass 2 (compile.awk) walks it and emits bytecode.
#   PS_T[n] type  PS_A..PS_D[n] operands  PS_L[n] line  PS_N[n]/PS_K[n,i] child list
# Function-like nodes ("fn") carry FN_*[n] records.  Scope bookkeeping uses SC_*.

function ps_error(msg, line) {
    if (PS_err == "") { PS_err = msg; PS_errline = line }
    PS_t = "eof"; PS_v = ""; PS_eoferr = 1
}

function ps_node(t, a, b, c, d,   n) {
    n = ++PS_nn
    PS_T[n] = t; PS_A[n] = a; PS_B[n] = b; PS_C[n] = c; PS_D[n] = d
    PS_N[n] = 0; PS_L[n] = PS_ln; DC_n[n] = 0
    return n
}
function ps_push(n, child) {
    if (child && child == PS_emptyblock) return
    PS_K[n, ++PS_N[n]] = child
}

function ps_next() { lx_next() }
function ps_is(p) { return PS_t == "p" && PS_v == p }
function ps_isid(name) { return PS_t == "id" && PS_v == name && !PS_esc }
function ps_eat(p) { if (PS_t == "p" && PS_v == p) { lx_next(); return 1 } return 0 }
function ps_expect(p) {
    if (PS_t == "p" && PS_v == p) { lx_next(); return 1 }
    ps_error("expected '" p "' but found '" PS_v "'", PS_ln)
    return 0
}
function ps_eatid(name) { if (ps_isid(name)) { lx_next(); return 1 } return 0 }
function ps_expectid(name) {
    if (ps_isid(name)) { lx_next(); return 1 }
    ps_error("expected '" name "'", PS_ln)
    return 0
}
function ps_semi() {
    if (PS_t == "p" && PS_v == ";") { lx_next(); return }
    if ((PS_t == "p" && PS_v == "}") || PS_t == "eof" || PS_nl) return
    ps_error("unexpected token '" PS_v "' (missing semicolon)", PS_ln)
}
function ps_unexpected() {
    ps_error("unexpected token " (PS_t == "eof" ? "end of input" : "'" PS_v "'"), PS_ln)
}

# peek the token after the current one; leaves lexer state untouched.
# Results in PK_t PK_v PK_nl PK_esc.
function ps_peek() {
    lx_save(90)
    lx_next()
    PK_t = PS_t; PK_v = PS_v; PK_nl = PS_nl; PK_esc = PS_esc
    lx_restore(90)
}
function ps_peekis(p) { ps_peek(); return PK_t == "p" && PK_v == p }

function ps_initwords(   n, i, w) {
    n = split("break case catch class const continue debugger default delete do else enum export extends false finally for function if import in instanceof new null return super switch this throw true try typeof var void while with", w, " ")
    for (i = 1; i <= n; i++) PS_rsv[w[i]] = 1
    n = split("implements interface let package private protected public static yield", w, " ")
    for (i = 1; i <= n; i++) PS_srsv[w[i]] = 1
    PS_protohex = utf16("__proto__")
    PS_inited = 1
}

# Identifier reference / binding / label validity.  kind: "ref" "bind" "label"
function ps_chkid(name, esc, kind) {
    if (name in PS_rsv) { ps_error("unexpected reserved word '" name "'", PS_ln); return 0 }
    if (PS_strict && (name in PS_srsv)) { ps_error("unexpected strict mode reserved word '" name "'", PS_ln); return 0 }
    if (name == "yield" && (PS_ingen || PS_strict)) { ps_error("'yield' is reserved here", PS_ln); return 0 }
    if (name == "await" && (PS_awaitres || PS_inasync)) { ps_error("'await' is reserved here", PS_ln); return 0 }
    if (PS_strict && kind == "bind" && (name == "eval" || name == "arguments")) { ps_error("invalid binding name '" name "' in strict mode", PS_ln); return 0 }
    if (name == "await") PS_awc++
    return 1
}

# ------------------------------------------------------------------ scopes
# SC_type: fn block catch switch for.  Keys (s,name): SC_lex[kind], SC_var, SC_par, SC_cp.
function sc_clearall(   k) {
    for (k in SC_lex) delete SC_lex[k]
    for (k in SC_var) delete SC_var[k]
    for (k in SC_par) delete SC_par[k]
    for (k in SC_cp) delete SC_cp[k]
    SC_n = 0; SC_cur = 0; DL_n = 0; CA_n = 0
}
function sc_touch(s, nm) { SC_names[s, ++SC_nm[s]] = nm }
function sc_push(type,   s) {
    s = ++SC_n
    SC_type[s] = type; SC_parent[s] = SC_cur; SC_nm[s] = 0; SC_nc[s] = 0; SC_dl[s] = 0
    SC_cur = s
    return s
}
# pop; returns the declaration list id of the lexical declarations (0 if none)
function sc_pop(   s, i, c, nm, par, keep, node, k, hoist) {
    s = SC_cur; par = SC_parent[s]
    for (i = 1; i <= SC_nc[s]; i++) {
        c = SC_cand[s, i]; nm = CA_name[c]; node = CA_node[c]
        keep = 1
        if (SC_type[s] == "fn") {
            if ((s, nm) in SC_lex || (s, nm) in SC_par) keep = 0
        } else if ((s, nm) in SC_lex && CA_org[c] != s) keep = 0
        if (!keep) continue
        if (SC_type[s] == "fn") {
            FN_hoist[node] = 1
            fn_addvar(PS_fn, nm, 1)
        } else {
            CA_org[c] = 0
            SC_cand[par, ++SC_nc[par]] = c
        }
    }
    for (i = 1; i <= SC_nm[s]; i++) {
        nm = SC_names[s, i]
        delete SC_lex[s, nm]; delete SC_var[s, nm]; delete SC_par[s, nm]; delete SC_cp[s, nm]
    }
    SC_nm[s] = 0
    SC_cur = par
    return SC_dl[s]
}
function dl_add(s, kind, name, node,   d, i) {
    d = SC_dl[s]
    if (!d) { d = SC_dl[s] = ++DL_n; DL_c[d] = 0; DL_using[d] = 0 }
    i = ++DL_c[d]
    DL_name[d, i] = name; DL_kind[d, i] = kind; DL_node[d, i] = node
}
# record a var / annexB var name in a function's hoisted list
function fn_addvar(f, name, annexb,   i) {
    if ((f, name) in FV_has) {
        return
    }
    FV_has[f, name] = 1
    i = ++FV_n[f]
    FV_name[f, i] = name; FV_ab[f, i] = annexb
}
function sc_declvar(name, forof,   s) {
    for (s = SC_cur; s; s = SC_parent[s]) {
        if ((s, name) in SC_lex) { ps_error("redeclaration of '" name "'", PS_ln); return }
        if (!((s, name) in SC_var)) { SC_var[s, name] = 1; sc_touch(s, name) }
        if (SC_type[s] == "fn") break
    }
    fn_addvar(PS_fn, name, 0)
}
# function declaration directly in a function/script body (var-like)
function sc_declfntop(name, node,   s) {
    s = SC_cur
    if ((s, name) in SC_lex) { ps_error("redeclaration of '" name "'", PS_ln); return }
    if (!((s, name) in SC_var)) { SC_var[s, name] = 1; sc_touch(s, name) }
    FF_node[PS_fn, ++FF_n[PS_fn]] = node
    fn_addvar(PS_fn, name, 0)
    FV_isfn[PS_fn, name] = 1
}
# let const class, module-level / block-level function declarations.
# kind: let const class function (strict or special) bfn (sloppy plain block function)
function sc_decllex(kind, name, node,   s, old) {
    s = SC_cur
    if ((s, name) in SC_lex) {
        old = SC_lex[s, name]
        if (!(old == "bfn" && kind == "bfn")) { ps_error("redeclaration of '" name "'", PS_ln); return }
        SC_lex[s, name] = kind
        dl_add(s, "function", name, node)
        return
    }
    if ((s, name) in SC_var || (s, name) in SC_cp || (s, name) in SC_par) { ps_error("redeclaration of '" name "'", PS_ln); return }
    SC_lex[s, name] = kind; sc_touch(s, name)
    dl_add(s, kind == "bfn" || kind == "function" ? "function" : kind, name, node)
}
function sc_declparam(name) {
    if (!((SC_cur, name) in SC_par)) { SC_par[SC_cur, name] = 1; sc_touch(SC_cur, name) }
}
function sc_addcand(name, node,   c) {
    c = ++CA_n
    CA_name[c] = name; CA_node[c] = node; CA_org[c] = SC_cur
    SC_cand[SC_cur, ++SC_nc[SC_cur]] = c
}

# ------------------------------------------------------------------ expressions

# is n an unparenthesised identifier or member expression valid as simple target?
function ps_simpletarget(n,   t) {
    t = PS_T[n]
    if (t == "id") {
        if (PS_strict && (PS_A[n] == "eval" || PS_A[n] == "arguments")) return 0
        return 1
    }
    if (t == "member") return 1
    if (t == "call") return !PS_strict
    if (t == "paren") return ps_simpletarget(PS_A[n])
    return 0
}

function ps_isassignop(op) {
    return op == "=" || op == "+=" || op == "-=" || op == "*=" || op == "/=" || op == "%=" || op == "**=" || op == "<<=" || op == ">>=" || op == ">>>=" || op == "&=" || op == "|=" || op == "^=" || op == "&&=" || op == "||=" || op == "??="
}


# anonymous function definition (for name inference)?
function ps_isanonfn(n) {
    while (PS_T[n] == "paren") n = PS_A[n]
    if (PS_T[n] == "fn") return FN_name[n] == "" && !FN_decl[n]
    if (PS_T[n] == "class") return PS_A[n] == ""
    return 0
}


function ps_binprec(   v) {
    if (PS_t == "p") {
        v = PS_v
        if (v == "??") return 1
        if (v == "||") return 2
        if (v == "&&") return 3
        if (v == "|") return 4
        if (v == "^") return 5
        if (v == "&") return 6
        if (v == "==" || v == "!=" || v == "===" || v == "!==") return 7
        if (v == "<" || v == ">" || v == "<=" || v == ">=") return 8
        if (v == "<<" || v == ">>" || v == ">>>") return 9
        if (v == "+" || v == "-") return 10
        if (v == "*" || v == "/" || v == "%") return 11
        if (v == "**") return 12
        return 0
    }
    if (PS_t == "id" && !PS_esc) {
        if (PS_v == "instanceof") return 8
        if (PS_v == "in" && !PS_noin) return 8
    }
    return 0
}

function ps_islog(n, op) { return PS_T[n] == "logic" && PS_A[n] == op }

function ps_isidref(n) {
    while (PS_T[n] == "paren") n = PS_A[n]
    return PS_T[n] == "id"
}
function ps_isprivmember(n) {
    while (PS_T[n] == "paren") n = PS_A[n]
    if (PS_T[n] == "chain") n = PS_A[n]
    return PS_T[n] == "member" && PS_C[n] == "priv"
}




# argument list into list of node n; PS_cvd handled by caller if cover is needed



# after '.' or '?.': IdentifierName or private name
function ps_member_name(base, optional,   n, line) {
    line = PS_ln
    if (PS_t == "id") {
        n = ps_node("member", base, utf16(PS_v), "dot", optional)
    } else if (PS_t == "priv") {
        ps_privuse(PS_v)
        n = ps_node("member", base, PS_v, "priv", optional)
    } else { ps_unexpected(); return base }
    PS_L[n] = line
    if (PS_T[base] == "super" && PS_t == "priv") ps_error("super private access", line)
    lx_next()
    return n
}

function ps_noteeval(   f) {
    for (f = PS_fn; f; f = PS_fnparent[f]) {
        FN_useseval[f] = 1; FN_usesargs[f] = 1; FN_usesthis[f] = 1
        if (FN_kind[f] != "arrow") break
    }
}

# ---- template literals ----

# ---- primary ----

function ps_checkregex(body, flags, line,   i, c, seen, msg) {
    for (i = 1; i <= length(flags); i++) {
        c = substr(flags, i, 1)
        if (index("dgimsuvy", c) == 0 || index(seen, c)) { ps_error("invalid regular expression flags", line); return }
        seen = seen c
    }
    if (index(flags, "u") && index(flags, "v")) { ps_error("invalid regular expression flags", line); return }
    msg = regex_check(body, flags)
    if (msg != "") ps_error("invalid regular expression: " msg, line)
}

function ps_fusethis(   f) {
    for (f = PS_fn; f; f = PS_fnparent[f]) {
        FN_usesthis[f] = 1
        if (FN_kind[f] != "arrow") break
    }
}
function ps_usesargs(   f) {
    if (PS_noargs) { ps_error("'arguments' is not allowed in class field initializer or static block", PS_ln); return }
    for (f = PS_fn; f; f = PS_fnparent[f]) {
        FN_usesargs[f] = 1
        if (FN_kind[f] != "arrow") break
    }
}

function ps_super(   line, n, a) {
    line = PS_ln
    lx_next()
    if (ps_is("(")) {
        if (!PS_sc) { ps_error("'super' call outside derived constructor", line); return 0 }
        n = ps_node("supercall"); PS_L[n] = line
        ps_args(n)
        ps_fusethis()
        return n
    }
    if (ps_is(".") || ps_is("[")) {
        if (!PS_sp) { ps_error("'super' property outside method", line); return 0 }
        ps_fusethis()
        return ps_node("super")
    }
    ps_error("unexpected 'super'", line)
    return 0
}

function ps_import_expr(   line, n, a, ph, o) {
    line = PS_ln
    lx_next()
    if (ps_is(".")) {
        lx_next()
        if (ps_isid("meta")) {
            if (!PS_module) { ps_error("import.meta outside module", line); return 0 }
            lx_next()
            return ps_node("importmeta")
        }
        if (ps_isid("source") || ps_isid("defer")) {
            ph = PS_v
            lx_next()
            if (!ps_is("(")) { ps_unexpected(); return 0 }
        } else { ps_unexpected(); return 0 }
    }
    if (!ps_is("(")) { ps_error("unexpected 'import'", line); return 0 }
    lx_next()
    n = ps_node("import", 0, 0, ph); PS_L[n] = line
    in0 = PS_noin; PS_noin = 0
    PS_A[n] = ps_assign()
    if (ps_eat(",")) {
        if (!ps_is(")")) {
            if (ph != "") { ps_error("import phase takes one argument", line); return n }
            PS_B[n] = ps_assign()
            ps_eat(",")
        }
    }
    PS_noin = in0
    ps_expect(")")
    return n
}

# ---- array / object literals (also cover grammar for patterns) ----

# property key: sets PS_pk (UTF-16 hex), PS_pkc (computed node), PS_pkt
function ps_numkey(t, digits, kind,   id) {
    if (t == "big") {
        id = big_parse(digits)
        if (!id) { unsupported("BigInt literal " digits); return "" }
        return str_hex(tostr(id))
    }
    return str_hex(tostr(ps_numval(digits, kind)))
}
# number literal text -> JS number value id
function ps_numval(digits, kind,   i, v) {
    if (kind == "legacy") {
        for (i = 1; i <= length(digits); i++) v = v * 8 + substr(digits, i, 1)
        return num(v)
    }
    return tonum(str(digits))
}


# one property definition in an object literal.  node "prop": A=key hex, B=value,
# C=kind (init short shortinit method get set spread proto), D=computed key node

# ------------------------------------------------------------------ cover grammar -> patterns
# Convert expression node n (array/object literal, assignment, target) to a pattern in place.
# bind=1: binding pattern (arrow parameters); bind=0: assignment pattern.
function ps_topattern(n, bmode,   t, i, e, c, p, k, cnt) {
    t = PS_T[n]
    if (t == "id") {
        if (PS_strict && (PS_A[n] == "eval" || PS_A[n] == "arguments")) return 0
        return 1
    }
    if (t == "member") return !bmode
    if (t == "paren") {
        if (bmode) return 0
        e = PS_A[n]
        while (PS_T[e] == "paren") e = PS_A[e]
        if (PS_T[e] == "call" || PS_T[e] == "chain") return 0
        return ps_simpletarget(e)
    }
    if (t == "arr" || t == "arrpat") {
        PS_T[n] = "arrpat"
        cnt = PS_N[n]
        for (i = 1; i <= cnt; i++) {
            e = PS_K[n, i]
            if (PS_T[e] == "hole") continue
            if (PS_T[e] == "spread" || PS_T[e] == "rest") {
                if (i != cnt || PS_D[n]) return 0
                PS_T[e] = "rest"
                if (!ps_toarg(PS_A[e], bmode)) return 0
                continue
            }
            if (!ps_toelem(e, bmode)) return 0
        }
        return 1
    }
    if (t == "obj" || t == "objpat") {
        PS_T[n] = "objpat"
        cnt = PS_N[n]
        for (i = 1; i <= cnt; i++) {
            p = PS_K[n, i]
            if (PS_T[p] == "pprop") { if (!ps_toelem(PS_B[p], bmode)) return 0; continue }
            if (PS_T[p] == "rest") { if (i != cnt || !ps_toarg(PS_A[p], bmode)) return 0; continue }
            k = PS_C[p]
            if (k == "spread") {
                if (i != cnt || PS_D[n]) return 0
                PS_T[p] = "rest"; PS_A[p] = PS_B[p]
                e = PS_A[p]
                if (PS_T[e] == "arr" || PS_T[e] == "obj" || PS_T[e] == "arrpat" || PS_T[e] == "objpat") return 0
                if (!ps_toarg(e, bmode)) return 0
                continue
            }
            if (k == "init" || k == "proto") {
                if (!ps_toelem(PS_B[p], bmode)) return 0
            } else if (k == "short" || k == "shortinit") {
                e = PS_B[p]
                if (PS_T[e] == "default") e = PS_A[e]
                if (PS_strict && (PS_A[e] == "eval" || PS_A[e] == "arguments")) return 0
            } else return 0
            PS_T[p] = "pprop"
        }
        return 1
    }
    return 0
}
# rest argument: plain target or (array/object pattern for arrays)
function ps_toarg(n, bmode) {
    if (PS_T[n] == "assign" || PS_T[n] == "default") return 0
    return ps_topattern(n, bmode)
}
# element with optional default
function ps_toelem(e, bmode,   t, tmp) {
    t = PS_T[e]
    if (t == "assign") {
        if (PS_A[e] != "=") return 0
        tmp = PS_B[e]
        PS_T[e] = "default"; PS_A[e] = tmp; PS_B[e] = PS_C[e]
        return ps_topattern(tmp, bmode)
    }
    if (t == "default") return ps_topattern(PS_A[e], bmode)
    return ps_topattern(e, bmode)
}

# collect bound names of a pattern into FP list / declare them
function ps_declpattern(p, kind,   t, i, e) {
    t = PS_T[p]
    if (t == "id") { ps_declname(PS_A[p], kind); return }
    if (t == "default" || t == "rest") { ps_declpattern(PS_A[p], kind); return }
    if (t == "arrpat") {
        for (i = 1; i <= PS_N[p]; i++) { e = PS_K[p, i]; if (PS_T[e] != "hole") ps_declpattern(e, kind) }
        return
    }
    if (t == "objpat") {
        for (i = 1; i <= PS_N[p]; i++) {
            e = PS_K[p, i]
            if (PS_T[e] == "pprop") ps_declpattern(PS_B[e], kind)
            else ps_declpattern(PS_A[e], kind)
        }
    }
}
function ps_declname(name, kind) {
    if (kind == "var") sc_declvar(name, PS_forofvar)
    else if (kind == "let" || kind == "const") {
        if (name == "let") { ps_error("'let' is not a valid lexically bound name", PS_ln); return }
        sc_decllex(kind, name, 0)
    } else if (kind == "param") {
        sc_declparam(name)
        FP_name[PS_fn, ++FP_n[PS_fn]] = name
        if (name in PS_pnseen) PS_dup = 1
        PS_pnseen[name] = 1
    } else if (kind == "catch") {
        if ((SC_cur, name) in SC_lex) ps_error("duplicate catch parameter '" name "'", PS_ln)
        SC_lex[SC_cur, name] = "catchpat"; sc_touch(SC_cur, name)
    } else if (kind == "import") {
        if ((SC_cur, name) in SC_lex || (SC_cur, name) in SC_var) ps_error("duplicate import binding '" name "'", PS_ln)
        SC_lex[SC_cur, name] = "import"; sc_touch(SC_cur, name)
    }
}
function ps_hasexpr(p,   t, i, e) {
    t = PS_T[p]
    if (t == "default") return 1
    if (t == "rest") return ps_hasexpr(PS_A[p])
    if (t == "arrpat") {
        for (i = 1; i <= PS_N[p]; i++) { e = PS_K[p, i]; if (PS_T[e] != "hole" && ps_hasexpr(e)) return 1 }
        return 0
    }
    if (t == "objpat") {
        for (i = 1; i <= PS_N[p]; i++) {
            e = PS_K[p, i]
            if (PS_T[e] == "pprop") { if (PS_D[e] || ps_hasexpr(PS_B[e])) return 1 }
            else if (ps_hasexpr(PS_A[e])) return 1
        }
    }
    return 0
}

# name inference for anonymous function / class definitions
function ps_setname(expr, name) {
    while (PS_T[expr] == "paren") expr = PS_A[expr]
    if (PS_T[expr] == "fn") { if (FN_name[expr] == "" && !FN_decl[expr]) FN_name[expr] = name }
    else if (PS_T[expr] == "class") { if (PS_A[expr] == "") CL_inferred[expr] = name }
}

# ------------------------------------------------------------------ binding patterns
function ps_bindtarget(   n, name, esc) {
    if (ps_is("[")) return ps_bind_array()
    if (ps_is("{")) return ps_bind_object()
    if (PS_t == "id") {
        name = PS_v; esc = PS_esc
        if (!ps_chkid(name, esc, "bind")) return 0
        n = ps_node("id", name)
        lx_next()
        return n
    }
    ps_unexpected()
    return 0
}

# ------------------------------------------------------------------ parenthesis, arrows
function ps_isarrow(n) { return PS_T[n] == "fn" && FN_kind[n] == "arrow" && !FN_paren[n] }


# params: seq-list of cover items -> param list node (convert to binding patterns)
function ps_arrow_from_id(idn, isasync, sp, line,   params) {
    params = ps_node("params")
    ps_push(params, idn)
    return ps_arrow(params, isasync, sp, line)
}
# async x => ...   (current token is `async`, next token is an identifier on the same line)
function ps_async_arrow_id(   sp, line, params, name, esc, idn, saveidx) {
    sp = PS_s; line = PS_ln; saveidx = 88
    lx_save(saveidx)
    lx_next()
    name = PS_v; esc = PS_esc
    if (!ps_chkid(name, esc, "bind")) { lx_restore(saveidx); return 0 }
    if (name == "await") { ps_error("'await' is not a valid async arrow parameter", line); return 0 }
    idn = ps_node("id", name)
    lx_next()
    if (!ps_is("=>") || PS_nl) { lx_restore(saveidx); return 0 }
    params = ps_node("params")
    ps_push(params, idn)
    return ps_arrow(params, 1, sp, line)
}
# async ( ... ) call or arrow head; current token is `async`, next is "(" same line
function ps_args_cover(n,   in0, trail) {
    ps_expect("(")
    in0 = PS_noin; PS_noin = 0
    trail = 0
    while (!ps_is(")") && !PS_err) {
        if (ps_is("...")) {
            lx_next()
            ps_push(n, ps_node("spread", ps_assign()))
        } else ps_push(n, ps_assign())
        if (!ps_is(")")) {
            if (!ps_expect(",")) break
            if (ps_is(")")) trail = 1
        }
    }
    AC_trail[n] = trail
    PS_noin = in0
    ps_expect(")")
}

# ------------------------------------------------------------------ functions
function ps_ctxpush(   d) {
    d = ++CX_d
    CX_strict[d] = PS_strict; CX_inasync[d] = PS_inasync; CX_ingen[d] = PS_ingen
    CX_awaitres[d] = PS_awaitres; CX_infn[d] = PS_infn; CX_nt[d] = PS_nt; CX_sp[d] = PS_sp
    CX_sc[d] = PS_sc; CX_inparam[d] = PS_inparam; CX_noargs[d] = PS_noargs
    CX_inloop[d] = PS_inloop; CX_insw[d] = PS_insw; CX_lblbase[d] = PS_lblbase; CX_nlbl[d] = PS_nlbl
    CX_noin[d] = PS_noin; CX_cvd[d] = PS_cvd; CX_fn[d] = PS_fn; CX_top[d] = PS_fnkind_top
    CX_ci[d] = PS_ci; CX_cil[d] = PS_cil; CX_dup[d] = PS_dup; CX_forofvar[d] = PS_forofvar
    CX_clo[d] = PS_clocnt
    CX_ac[d] = PS_ac; CX_yc[d] = PS_yc; CX_awc[d] = PS_awc
    PS_ac = 0; PS_yc = 0; PS_awc = 0
}
function ps_ctxpop(   d) {
    d = CX_d--
    PS_strict = CX_strict[d]; PS_inasync = CX_inasync[d]; PS_ingen = CX_ingen[d]
    PS_awaitres = CX_awaitres[d]; PS_infn = CX_infn[d]; PS_nt = CX_nt[d]; PS_sp = CX_sp[d]
    PS_sc = CX_sc[d]; PS_inparam = CX_inparam[d]; PS_noargs = CX_noargs[d]
    PS_inloop = CX_inloop[d]; PS_insw = CX_insw[d]; PS_lblbase = CX_lblbase[d]
    PS_noin = CX_noin[d]; PS_cvd = CX_cvd[d]; PS_fn = CX_fn[d]; PS_fnkind_top = CX_top[d]
    PS_ci = CX_ci[d]; PS_cil = CX_cil[d]; PS_dup = CX_dup[d]; PS_forofvar = CX_forofvar[d]
    PS_nlbl = CX_nlbl[d]
    PS_ac = CX_ac[d]; PS_yc = CX_yc[d]; PS_awc = CX_awc[d]
}

function ps_fnnode(kind, isasync, isgen, name, spos,   n) {
    n = ps_node("fn")
    FN_kind[n] = kind; FN_name[n] = name; FN_bind[n] = name
    FN_async[n] = isasync; FN_gen[n] = isgen; FN_strict[n] = PS_strict
    FN_decl[n] = 0; FN_expr[n] = 0; FN_params[n] = 0; FN_simple[n] = 1; FN_pexprs[n] = 0
    FN_len[n] = 0; FN_body[n] = 0; FV_n[n] = 0; FF_n[n] = 0; FP_n[n] = 0
    FN_selfbind[n] = 0; FN_usesargs[n] = 0; FN_useseval[n] = 0; FN_usesthis[n] = 0
    FN_hoist[n] = 0; FN_default[n] = 0; FN_tla[n] = 0; FN_dyn[n] = 0; FN_paren[n] = 0
    PS_DL[n] = 0; PS_S[n] = spos; PS_E[n] = spos
    PS_clocnt++
    return n
}

# formal parameters.  Token is "(" ; consumes through ")".
function ps_params(n,   params, cnt, p, len, seenopt, i, hx, simple) {
    params = ps_node("params")
    FN_params[n] = params
    ps_expect("(")
    PS_inparam = 1
    ps_paramlist(params, ")")
    PS_inparam = 0
    ps_expect(")")
    ps_params_done(n, params)
}
function ps_paramlist(params, endp,   p) {
    while (!PS_err) {
        if (endp == ")" ? ps_is(")") : PS_t == "eof") break
        if (ps_is("...")) {
            lx_next()
            p = ps_node("rest", ps_bindtarget())
            ps_push(params, p)
            if (ps_is("=")) { ps_error("rest parameter may not have a default", PS_ln); return }
            if (endp == ")" ? !ps_is(")") : PS_t != "eof") { ps_error("rest parameter must be last", PS_ln); return }
            break
        }
        ps_push(params, ps_bindelem())
        if (endp == ")" ? !ps_is(")") : PS_t != "eof") { if (!ps_expect(",")) break }
    }
}
# declare parameter names, compute FN_simple / FN_len / FN_pexprs
function ps_params_done(n, params,   i, p, t, len, counting, k, nm) {
    PS_dup = 0
    len = 0; counting = 1
    for (i = 1; i <= PS_N[params]; i++) {
        p = PS_K[params, i]; t = PS_T[p]
        if (t != "id") FN_simple[n] = 0
        if (t == "default" || t == "rest") counting = 0
        if (counting) len++
        if (ps_hasexpr(p)) FN_pexprs[n] = 1
        ps_declpattern(p, "param")
    }
    FN_len[n] = len
    FN_dup[n] = PS_dup
    for (k = 1; k <= FP_n[n]; k++) delete PS_pnseen[FP_name[n, k]]
}

# function / method body "{ ... }" into FN_body; handles directives.
function ps_usestrict(n, line, octseen,   i, nm) {
    if (octseen) ps_error("octal escape sequence before 'use strict'", line)
    if (!FN_simple[n]) ps_error("'use strict' with non-simple parameter list", line)
    if (PS_strict) return
    PS_strict = 1; FN_strict[n] = 1
    if (FN_kind[n] == "function" || FN_kind[n] == "arrow") ps_chkfnname(n)
    for (i = 1; i <= FP_n[n]; i++) {
        nm = FP_name[n, i]
        if ((nm in PS_srsv) || nm == "eval" || nm == "arguments") ps_error("invalid parameter name '" nm "' in strict mode", line)
    }
}
# strict-mode validity of the function's own name
function ps_chkfnname(n,   nm) {
    nm = FN_name[n]
    if (nm == "" || FN_dyn[n]) return
    if (PS_strict && ((nm in PS_srsv) || nm == "eval" || nm == "arguments") && (FN_selfbind[n] || FN_decl[n])) ps_error("invalid function name '" nm "' in strict mode", PS_ln)
}

# After `function`/method head: params + body in a fresh context.
# common epilogue: duplicate parameter rules, scope pop, context restore
function ps_fnfinish(n,   kind, i, nm) {
    kind = FN_kind[n]
    FN_strict[n] = PS_strict
    if (FN_dup[n] && (PS_strict || !FN_simple[n] || kind != "function")) ps_error("duplicate parameter name", PS_ln)
    PS_DL[n] = sc_pop()
    ps_ctxpop()
}


# function declaration.  Token is `function`.  defname: allow anonymous (export default)
# register a function declaration in the current scope
function ps_declfunction(n, name, isasync, isgen,   s) {
    s = SC_cur
    if (SC_type[s] == "fn" && !(PS_module && SC_parent[s] == 0)) {
        sc_declfntop(name, n)
    } else {
        sc_decllex(!PS_strict && !isasync && !isgen && SC_type[s] != "fn" ? "bfn" : "function", name, n)
        if (SC_type[s] == "fn") { FF_node[PS_fn, ++FF_n[PS_fn]] = n }
        else if (!PS_strict && !isasync && !isgen) sc_addcand(name, n)
    }
}

# object literal / class method.  Returns fn node.  Token is "(".

# arrow function.  params = "params" node of converted patterns; token is "=>"
function ps_chkstrictname(nm) {
    if (PS_strict && ((nm in PS_srsv) || nm == "eval" || nm == "arguments")) ps_error("invalid parameter name '" nm "' in strict mode", PS_ln)
}

function ps_yield(   line, n, delegate, yarg) {
    line = PS_ln
    if (PS_inparam) { ps_error("yield expression in parameters", line); return 0 }
    lx_next()
    PS_yc++
    delegate = 0; yarg = 0
    if (!PS_nl) {
        if (ps_is("*")) { delegate = 1; lx_next(); yarg = ps_assign() }
        else if (!(PS_t == "eof" || (PS_t == "p" && (PS_v == ")" || PS_v == "]" || PS_v == "}" || PS_v == "," || PS_v == ";" || PS_v == ":")) || (PS_t == "id" && !PS_esc && (PS_v == "in" || PS_v == "of")))) yarg = ps_assign()
    }
    n = ps_node("yield", yarg, delegate)
    PS_L[n] = line
    return n
}

# ------------------------------------------------------------------ statements
function ps_module_top() { return PS_module && PS_fn == PS_root && SC_type[SC_cur] == "fn" }

# is `let` at the current token the start of a lexical declaration?
function ps_letdecl(ctx) {
    ps_peek()
    if (ctx == 0) {
        if (PK_t == "id") return !(PK_v == "in" || PK_v == "instanceof" || (PK_v == "of" && 0)) || PK_esc
        return PK_t == "p" && (PK_v == "[" || PK_v == "{")
    }
    if (PK_t == "p" && PK_v == "[") { ps_error("lexical declaration cannot appear in a single-statement context", PS_ln); return 0 }
    if ((PK_t == "id" && !PK_nl && !(PK_v == "in" || PK_v == "instanceof")) || (PK_t == "p" && PK_v == "{" && !PK_nl)) {
        ps_error("lexical declaration cannot appear in a single-statement context", PS_ln)
    }
    return 0
}

function ps_ifbody_function(   b, f, line) {
    line = PS_ln
    if (PS_strict) { ps_error("function declaration not allowed in statement position", line); return 0 }
    ps_peek()
    if (PK_t == "p" && PK_v == "*") { ps_error("generator declaration not allowed in statement position", line); return 0 }
    b = ps_node("block")
    sc_push("block")
    ps_push(b, ps_function_decl(0, PS_s, 0))
    PS_DL[b] = sc_pop()
    return b
}





function ps_return(   n, line, a) {
    line = PS_ln
    if (!PS_infn) { ps_error("'return' outside function", line); return 0 }
    lx_next()
    a = 0
    if (!ps_is(";") && !ps_is("}") && PS_t != "eof" && !PS_nl) a = ps_expr_in()
    ps_semi()
    n = ps_node("return", a); PS_L[n] = line
    return n
}
function ps_throw(   n, line, a) {
    line = PS_ln
    lx_next()
    if (PS_nl) { ps_error("line terminator after 'throw'", line); return 0 }
    a = ps_expr_in()
    ps_semi()
    n = ps_node("throw", a); PS_L[n] = line
    return n
}
function ps_breakcont(kw,   n, line, label, i, found) {
    line = PS_ln
    lx_next()
    label = ""
    if (PS_t == "id" && !PS_nl && !(PS_v in PS_rsv && !PS_esc)) {
        label = PS_v
        found = 0
        for (i = PS_lblbase + 1; i <= PS_nlbl; i++) {
            if (PS_lbl[i] == label) {
                found = 1
                if (kw == "continue" && PS_lbltype[i] != "loop") { ps_error("continue target is not an iteration statement", line); return 0 }
            }
        }
        if (!found) { ps_error("undefined label '" label "'", line); return 0 }
        lx_next()
    } else {
        if (kw == "continue" && !PS_inloop) { ps_error("'continue' outside loop", line); return 0 }
        if (kw == "break" && !PS_inloop && !PS_insw) { ps_error("'break' outside loop or switch", line); return 0 }
    }
    ps_semi()
    n = ps_node(kw, label); PS_L[n] = line
    return n
}

# ------------------------------------------------------------------ classes
function ps_privuse(name) {
    if (!PC_d) { if (!PS_evalpriv) ps_error("private name '#" name "' used outside a class", PS_ln); return }
    PC_un[PC_d, ++PC_nu[PC_d]] = name
}
function ps_privdecl(name, kind, isstatic,   old) {
    if (name == "constructor") { ps_error("'#constructor' is not a valid private name", PS_ln); return }
    if ((PC_d, name) in PC_kind) {
        old = PC_kind[PC_d, name]
        if (!((old == "get" && kind == "set") || (old == "set" && kind == "get")) || PC_st[PC_d, name] != isstatic) {
            ps_error("duplicate private name '#" name "'", PS_ln); return
        }
        PC_kind[PC_d, name] = "pair"
        return
    }
    PC_kind[PC_d, name] = kind; PC_st[PC_d, name] = isstatic
    PC_nm[PC_d, ++PC_nn[PC_d]] = name
}
function ps_privend(cls,   i, nm, outer) {
    outer = PC_d - 1
    for (i = 1; i <= PC_nu[PC_d]; i++) {
        nm = PC_un[PC_d, i]
        if ((PC_d, nm) in PC_kind) continue
        if (outer) PC_un[outer, ++PC_nu[outer]] = nm
        else if (!PS_evalpriv) ps_error("undeclared private name '#" nm "'", PS_ln)
    }
    for (i = 1; i <= PC_nn[PC_d]; i++) {
        nm = PC_nm[PC_d, i]
        CL_pn[cls, ++CL_np[cls]] = nm
        delete PC_kind[PC_d, nm]; delete PC_st[PC_d, nm]
    }
    PC_d--
}

# class definition.  Token is `class`.
function ps_field_init(spos,   n) {
    n = ps_fnnode("field", 0, 0, "", spos)
    ps_ctxpush()
    PS_fnparent[n] = PS_fn; PS_fn = n
    PS_inasync = 0; PS_ingen = 0; PS_awaitres = PS_module
    PS_infn = 0; PS_nt = 1; PS_sp = 1; PS_sc = 0; PS_noargs = 1
    PS_inloop = 0; PS_insw = 0; PS_lblbase = PS_nlbl; PS_noin = 0; PS_cvd = 0; PS_fnkind_top = 0; PS_ci = ""
    sc_push("fn")
    FN_params[n] = ps_node("params")
    FN_expr[n] = 1
    FN_body[n] = ps_assign()
    PS_E[n] = PS_pe
    ps_fnfinish(n)
    return n
}
function ps_static_block(   n, body, spos) {
    spos = PS_s
    n = ps_fnnode("static", 0, 0, "", spos)
    ps_ctxpush()
    PS_fnparent[n] = PS_fn; PS_fn = n
    PS_inasync = 0; PS_ingen = 0; PS_awaitres = 1
    PS_infn = 0; PS_nt = 1; PS_sp = 1; PS_sc = 0; PS_noargs = 1
    PS_inloop = 0; PS_insw = 0; PS_lblbase = PS_nlbl; PS_noin = 0; PS_cvd = 0; PS_fnkind_top = 0; PS_ci = ""
    sc_push("fn")
    FN_params[n] = ps_node("params")
    body = ps_node("body")
    FN_body[n] = body
    ps_expect("{")
    while (!ps_is("}") && PS_t != "eof" && !PS_err) ps_push(body, ps_stmtitem())
    PS_E[n] = PS_e
    ps_expect("}")
    PS_E[n] = PS_pe
    ps_fnfinish(n)
    return ps_node_cmem_block(n)
}
function ps_node_cmem_block(f,   m) {
    m = ps_node("cmem", "", f, "block", 0)
    CM_static[m] = 1; CM_priv[m] = ""
    return m
}

# ------------------------------------------------------------------ program / entry points
function ps_reset(   k) {
    sc_clearall()
    for (k in FV_has) delete FV_has[k]
    for (k in FV_isfn) delete FV_isfn[k]
    for (k in PS_pnseen) delete PS_pnseen[k]
    for (k in PC_kind) delete PC_kind[k]
    for (k in PC_st) delete PC_st[k]
    for (k in PS_ctorfn_seen) delete PS_ctorfn_seen[k]
    PC_d = 0; CX_d = 0
    PS_nn = 0; PS_err = ""; PS_errline = 1; PS_eoferr = 0
    PS_strict = 0; PS_inasync = 0; PS_ingen = 0; PS_awaitres = 0; PS_infn = 0
    PS_nt = 0; PS_sp = 0; PS_sc = 0; PS_inparam = 0; PS_noargs = 0
    PS_inloop = 0; PS_insw = 0; PS_nlbl = 0; PS_lblbase = 0
    PS_noin = 0; PS_cvd = 0; PS_ci = ""; PS_cil = 0
    PS_ac = 0; PS_yc = 0; PS_hastla = 0; PS_clocnt = 0; PS_dup = 0
    PS_forofvar = 0; PS_oct_seen = 0; PS_evalpriv = 0; PS_module = 0
    PS_sn = 0; PS_ad = 0; PS_pd = 0; PS_awc = 0
    PS_fn = 0; PS_fnkind_top = 0; PS_root = 0; PS_emptyblock = 0
}

# Parse a whole compilation unit.  goal: script | module | eval [strict] [fn] [method] [ctor] [field] [priv]
function js_parse(source, goal, realm,   g, n, i, mode, root) {
    if (!PS_inited) ps_initwords()
    ps_reset()
    n = split(goal, g, " ")
    mode = g[1]
    PS_sid = ++PS_sidn
    SrcText[PS_sid] = source
    lx_init(source, mode == "module")
    PS_eoferr = 0; PS_t = ""; PS_e = 1; PS_ln = 1
    lx_next()
    root = ps_program(mode, g, n)
    if (PS_err == "" && PS_t != "eof") ps_unexpected()
    if (PS_err != "") { ERRLINE = PS_errline; fail("SyntaxError", PS_err); return 0 }
    return cg_program(root)
}

function ps_program(mode, g, ng,   root, i, body, s, directives, raw, flag) {
    PS_module = (mode == "module")
    if (mode == "eval") {
        for (i = 2; i <= ng; i++) {
            flag = g[i]
            if (flag == "strict") PS_strict = 1
            else if (flag == "fn") PS_nt = 1
            else if (flag == "method") { PS_nt = 1; PS_sp = 1 }
            else if (flag == "ctor") { PS_nt = 1; PS_sp = 1; PS_sc = 1 }
            else if (flag == "field") { PS_nt = 1; PS_sp = 1; PS_noargs = 1 }
            else if (flag == "priv") PS_evalpriv = 1
        }
    }
    if (PS_module) { PS_strict = 1; PS_inasync = 1; PS_awaitres = 1 }
    root = ps_fnnode(mode, 0, 0, "", 1)
    PS_root = root; PS_fn = root; PS_fnparent[root] = 0; PS_fnkind_top = 1
    FN_params[root] = ps_node("params")
    body = ps_node("body")
    FN_body[root] = body
    if (PS_module) { MI_n[root] = 0; ME_n[root] = 0; MR_n[root] = 0 }
    sc_push("fn")
    directives = 1
    PS_oct_seen = 0
    while (PS_t != "eof" && !PS_err) {
        s = ps_stmtitem()
        ps_push(body, s)
        if (directives) {
            if (PS_T[s] == "expr" && PS_T[PS_A[s]] == "str") {
                raw = PS_B[PS_A[s]]
                if (raw == "\"use strict\"" || raw == "'use strict'") ps_usestrict(root, PS_L[s], PS_oct_seen)
                else if (PS_C[PS_A[s]]) PS_oct_seen = 1
            } else directives = 0
        }
    }
    if (PS_module && !PS_err) module_early(root)
    FN_tla[root] = PS_hastla
    FN_strict[root] = PS_strict
    PS_E[root] = LX_len + 1
    PS_DL[root] = sc_pop()
    return root
}

# set up an enclosing dummy script context for dynamic function parsing
function ps_dyninit(kind,   root) {
    ps_reset()
    root = ps_fnnode("script", 0, 0, "", 1)
    PS_root = root; PS_fn = root; PS_fnparent[root] = 0
    sc_push("fn")
    return root
}
# validate params or body text of new Function() separately.  Returns "" or message.
function ps_dyncheck(kind, what, src,   n, isasync, isgen, s, directives, raw, ok) {
    ps_reset()
    isasync = (kind == "async" || kind == "asyncgenerator")
    isgen = (kind == "generator" || kind == "asyncgenerator")
    PS_sid = ++PS_sidn
    SrcText[PS_sid] = src
    lx_init(src, 0)
    PS_eoferr = 0; PS_t = ""; PS_e = 1; PS_ln = 1
    lx_next()
    PS_root = ps_fnnode("script", 0, 0, "", 1); PS_fn = PS_root; PS_fnparent[PS_root] = 0
    sc_push("fn")
    n = ps_fnnode("function", isasync, isgen, "anonymous", 1)
    FN_dyn[n] = 1
    ps_ctxpush()
    PS_fnparent[n] = PS_fn; PS_fn = n
    PS_inasync = isasync; PS_ingen = isgen; PS_awaitres = 0
    PS_infn = 1; PS_nt = 1; PS_sp = 0; PS_sc = 0
    sc_push("fn")
    FN_params[n] = ps_node("params")
    FN_body[n] = ps_node("body")
    if (what == "params") {
        PS_inparam = 1
        ps_paramlist(FN_params[n], "eof")
        PS_inparam = 0
        ps_params_done(n, FN_params[n])
        if (PS_t != "eof") ps_unexpected()
    } else {
        directives = 1
        while (PS_t != "eof" && !PS_err) {
            s = ps_stmtitem()
            ps_push(FN_body[n], s)
            if (directives) {
                if (PS_T[s] == "expr" && PS_T[PS_A[s]] == "str") {
                    raw = PS_B[PS_A[s]]
                    if (raw == "\"use strict\"" || raw == "'use strict'") ps_usestrict(n, PS_L[s], PS_oct_seen)
                } else directives = 0
            }
        }
    }
    if (PS_err == "") ps_fnfinish(n)
    return PS_err
}

# new Function(...) / GeneratorFunction etc.  Returns the function's unit id.
function js_parse_function(kind, params, body, realm,   prefix, full, msg, n, isasync) {
    if (!PS_inited) ps_initwords()
    isasync = (kind == "async" || kind == "asyncgenerator")
    prefix = (isasync ? "async " : "") "function" ((kind == "generator" || kind == "asyncgenerator") ? "*" : "")
    msg = ps_dyncheck(kind, "params", params)
    if (msg == "") msg = ps_dyncheck(kind, "body", body)
    if (msg != "") { ERRLINE = PS_errline; fail("SyntaxError", msg); return 0 }
    full = prefix " anonymous(" params "\n) {\n" body "\n}"
    ps_reset()
    PS_sid = ++PS_sidn
    SrcText[PS_sid] = full
    lx_init(full, 0)
    PS_eoferr = 0; PS_t = ""; PS_e = 1; PS_ln = 1
    lx_next()
    PS_root = ps_fnnode("script", 0, 0, "", 1); PS_fn = PS_root; PS_fnparent[PS_root] = 0
    sc_push("fn")
    if (isasync) { PS_pasync_start = PS_s; lx_next() }
    n = ps_function_expr(isasync)
    if (PS_err == "" && PS_t != "eof") ps_unexpected()
    if (PS_err != "") { ERRLINE = PS_errline; fail("SyntaxError", PS_err); return 0 }
    FN_dyn[n] = 1; FN_selfbind[n] = 0; FN_name[n] = "anonymous"
    return cg_program(n)
}

function js_source(u) { return substr(SrcText[SrcId[u]], SrcPos[u], SrcLen[u]) }

# ------------------------------------------------------------------ expressions (hot path)
# mawk's evaluation stack is 1024 cells shared by ALL active frames, one cell per
# formal parameter (locals included).  Functions on the recursion path therefore keep
# few locals: state that must survive a recursive call lives in node fields, in
# depth-indexed arrays (AD_*, PD_*), or on the PS_sk save stack.
function ps_expr(   n) {
    n = ps_assign()
    if (PS_t == "p" && PS_v == ",") return ps_expr_seq(n)
    return n
}
function ps_expr_seq(n,   s) {
    s = ps_node("seq"); ps_push(s, n)
    while (PS_t == "p" && PS_v == "," && !PS_err) { lx_next(); ps_push(s, ps_assign()) }
    return s
}
function ps_expr_in(   n) {
    PS_sk[++PS_sn] = PS_noin; PS_noin = 0
    n = ps_expr()
    PS_noin = PS_sk[PS_sn--]
    return n
}
function ps_assign_in(   n) {
    PS_sk[++PS_sn] = PS_noin; PS_sk[++PS_sn] = PS_cvd; PS_noin = 0; PS_cvd = 0
    n = ps_assign()
    PS_cvd = PS_sk[PS_sn--]; PS_noin = PS_sk[PS_sn--]
    return n
}

function ps_assign() {
    if (PS_t == "id" && PS_v == "yield" && !PS_esc && PS_ingen) return ps_yield()
    PS_ad++
    AD_ci[PS_ad] = PS_ci; AD_cil[PS_ad] = PS_cil; AD_sp[PS_ad] = PS_s; AD_ln[PS_ad] = PS_ln
    PS_ci = ""
    AD_n[PS_ad] = ps_binary(0)
    if (PS_t == "p" && PS_v == "?" && !PS_err && !ps_isarrow(AD_n[PS_ad])) AD_n[PS_ad] = ps_cond_tail(AD_n[PS_ad])
    AD_n[PS_ad] = ps_assign_fin(AD_n[PS_ad], PS_ad)
    PS_ad--
    return AD_n[PS_ad+1]
}
function ps_iscalltarget(n,   e) {
    e = n
    while (PS_T[e] == "paren" || PS_T[e] == "chain") e = PS_A[e]
    return PS_T[e] == "call"
}
function ps_assign_fin(n, d,   t, a, op) {
    t = PS_T[n]
    if (ps_isarrow(n)) { PS_ci = AD_ci[d]; PS_cil = AD_cil[d]; return n }
    if (PS_ci != "" && t != "arr" && t != "obj") ps_error(PS_ci, PS_cil)
    if (PS_t == "p" && !PS_err) {
        op = PS_v
        if (op == "=>" && t == "id" && !PS_nl) {
            PS_ci = AD_ci[d]; PS_cil = AD_cil[d]
            return ps_arrow_from_id(n, 0, AD_sp[d], AD_ln[d])
        }
        if (ps_isassignop(op)) {
            if (op == "=" && (t == "arr" || t == "obj")) {
                if (!ps_topattern(n, 0)) { ps_error("invalid destructuring assignment target", AD_ln[d]); return n }
                PS_ci = ""
            } else if ((op == "&&=" || op == "||=" || op == "??=") && ps_iscalltarget(n)) {
                ps_error("invalid assignment target", AD_ln[d]); return n
            } else if (!ps_simpletarget(n)) { ps_error("invalid assignment target", AD_ln[d]); return n }
            if (PS_ci != "") ps_error(PS_ci, PS_cil)
            a = ps_node("assign", op, n, 0)
            PS_L[a] = AD_ln[d]
            lx_next()
            PS_sk[++PS_sn] = PS_cvd; PS_cvd = 0
            PS_C[a] = ps_assign()
            PS_cvd = PS_sk[PS_sn--]
            if (t == "id" && (op == "=" || op == "&&=" || op == "||=" || op == "??=")) ps_setname(PS_C[a], PS_A[n])
            PS_ci = AD_ci[d]; PS_cil = AD_cil[d]
            return a
        }
    }
    if (PS_ci != "") {
        if (PS_cvd == 0) ps_error(PS_ci, PS_cil)
        else if (AD_ci[d] != "") { PS_ci = AD_ci[d]; PS_cil = AD_cil[d] }
    } else { PS_ci = AD_ci[d]; PS_cil = AD_cil[d] }
    return n
}

function ps_cond_tail(c,   n) {
    n = ps_node("cond", c, 0, 0)
    lx_next()
    PS_sk[++PS_sn] = PS_cvd; PS_sk[++PS_sn] = PS_noin
    PS_cvd = 0; PS_noin = 0
    PS_B[n] = ps_assign()
    PS_noin = PS_sk[PS_sn]
    ps_expect(":")
    PS_C[n] = ps_assign()
    PS_noin = PS_sk[PS_sn]; PS_cvd = PS_sk[PS_sn - 1]; PS_sn -= 2
    return n
}

function ps_binary(minprec) {
    PS_bd++
    if (PS_t == "priv") {
        if (minprec > 8) { ps_unexpected(); PS_bd--; return 0 }
        BD_l[PS_bd] = ps_node("privin", PS_v, 0)
        ps_privuse(PS_v)
        lx_next()
        if (!ps_isid("in") || PS_noin) { ps_unexpected(); PS_bd--; return BD_l[PS_bd+1] }
        lx_next()
        PS_B[BD_l[PS_bd]] = ps_binary(9)
        if (ps_isarrow(PS_B[BD_l[PS_bd]])) { ps_error("unexpected arrow function after 'in'", PS_ln); PS_bd--; return BD_l[PS_bd+1] }
    } else BD_l[PS_bd] = ps_unary()
    while (!PS_err && !ps_isarrow(BD_l[PS_bd])) {
        BD_p[PS_bd] = ps_binprec()
        if (BD_p[PS_bd] == 0 || BD_p[PS_bd] < minprec) break
        if (BD_p[PS_bd] == 12) {
            if (PS_T[BD_l[PS_bd]] == "unary" || PS_T[BD_l[PS_bd]] == "await") { ps_error("unary operator before '**'", PS_ln); PS_bd--; return BD_l[PS_bd+1] }
            if (PS_T[BD_l[PS_bd]] == "privin") break
        }
        BD_n[PS_bd] = ps_node("bin", PS_v, BD_l[PS_bd], 0)
        if (PS_v == "??" || PS_v == "||" || PS_v == "&&") PS_T[BD_n[PS_bd]] = "logic"
        lx_next()
        PS_C[BD_n[PS_bd]] = ps_binary(BD_p[PS_bd] == 12 ? BD_p[PS_bd] : BD_p[PS_bd] + 1)
        if (PS_T[BD_n[PS_bd]] == "logic") ps_chklogic(BD_n[PS_bd])
        BD_l[PS_bd] = BD_n[PS_bd]
    }
    PS_bd--
    return BD_l[PS_bd+1]
}
function ps_chklogic(n) {
    if (PS_A[n] == "??") {
        if (ps_islog(PS_B[n], "||") || ps_islog(PS_B[n], "&&") || ps_islog(PS_C[n], "||") || ps_islog(PS_C[n], "&&")) ps_error("cannot mix '??' with '||' or '&&'", PS_ln)
    } else if (ps_islog(PS_B[n], "??") || ps_islog(PS_C[n], "??")) ps_error("cannot mix '??' with '||' or '&&'", PS_ln)
}

function ps_unary(   n) {
    if (PS_t == "p") {
        if (PS_v == "!" || PS_v == "~" || PS_v == "+" || PS_v == "-") {
            n = ps_node("unary", PS_v, 0); lx_next(); PS_B[n] = ps_unary()
            return n
        }
        if (PS_v == "++" || PS_v == "--") {
            n = ps_node("update", PS_v, 1, 0); lx_next(); PS_C[n] = ps_unary()
            if (!ps_simpletarget(PS_C[n])) ps_error("invalid update target", PS_L[n])
            return n
        }
    } else if (PS_t == "id" && !PS_esc) {
        if (PS_v == "typeof" || PS_v == "void" || PS_v == "delete") {
            n = ps_node("unary", PS_v, 0); lx_next(); PS_B[n] = ps_unary()
            if (PS_A[n] == "delete") ps_chkdelete(PS_B[n], PS_L[n])
            return n
        }
        if (PS_v == "await" && PS_inasync) return ps_await()
    }
    if (PS_t == "id" && PS_v == "new" && !PS_esc) n = ps_new()
    else n = ps_primary()
    if (ps_isarrow(n)) return n
    n = ps_suffix(n, 1)
    if (PS_t == "p" && (PS_v == "++" || PS_v == "--") && !PS_nl && !PS_err && !ps_isarrow(n)) return ps_postfix_tail(n)
    return n
}
function ps_chkdelete(a, line) {
    if (PS_strict && ps_isidref(a)) ps_error("delete of an unqualified identifier in strict mode", line)
    if (ps_isprivmember(a)) ps_error("delete of a private field", line)
}
function ps_postfix_tail(n,   u) {
    if (!ps_simpletarget(n)) { ps_error("invalid update target", PS_ln); return n }
    u = ps_node("update", PS_v, 0, n)
    lx_next()
    return u
}
function ps_await(   n) {
    if (PS_inparam) { ps_error("await in parameters", PS_ln); return 0 }
    n = ps_node("await", 0)
    lx_next(); PS_ac++
    if (PS_fnkind_top) PS_hastla = 1
    PS_A[n] = ps_unary()
    return n
}

function ps_lhs(   n) {
    if (PS_t == "id" && PS_v == "new" && !PS_esc) n = ps_new()
    else n = ps_primary()
    if (ps_isarrow(n)) return n
    return ps_suffix(n, 1)
}

function ps_new(   n) {
    n = ps_node("new", 0)
    lx_next()
    if (ps_is(".")) {
        lx_next()
        if (!ps_isid("target")) { ps_error("expected 'target'", PS_ln); return 0 }
        if (!PS_nt) { ps_error("new.target outside function", PS_L[n]); return 0 }
        lx_next()
        PS_T[n] = "newtarget"
        return n
    }
    if (PS_t == "id" && PS_v == "new" && !PS_esc) PS_A[n] = ps_new()
    else PS_A[n] = ps_primary()
    if (PS_T[PS_A[n]] == "import" || PS_T[PS_A[n]] == "supercall") { ps_error("invalid new expression", PS_L[n]); return n }
    PS_A[n] = ps_suffix(PS_A[n], 0)
    if (ps_is("(")) ps_args(n)
    return n
}

function ps_args(n) {
    ps_expect("(")
    PS_sk[++PS_sn] = PS_cvd; PS_sk[++PS_sn] = PS_noin
    PS_cvd = 0; PS_noin = 0
    while (!ps_is(")") && !PS_err) {
        if (ps_is("...")) { lx_next(); ps_push(n, ps_node("spread", ps_assign())) }
        else ps_push(n, ps_assign())
        if (!ps_is(")")) { if (!ps_expect(",")) break }
    }
    PS_noin = PS_sk[PS_sn--]; PS_cvd = PS_sk[PS_sn--]
    ps_expect(")")
}

function ps_suffix(n, allowcall,   c, opt) {
    opt = 0
    while (!PS_err) {
        if (PS_t == "p") {
            if (PS_v == ".") { lx_next(); n = ps_member_name(n, 0); continue }
            if (PS_v == "?.") {
                if (!allowcall) { ps_error("optional chain in new expression", PS_ln); return n }
                opt = 1
                lx_next()
                if (ps_is("(")) { c = ps_node("call", n, 0, 0, 1); ps_args(c); n = c }
                else if (ps_is("[")) {
                    c = ps_node("member", n, 0, "computed", 1); lx_next()
                    PS_B[c] = ps_expr_in(); ps_expect("]"); n = c
                } else if (PS_t == "tpl") { ps_error("template in optional chain", PS_ln); return n }
                else n = ps_member_name(n, 1)
                continue
            }
            if (PS_v == "[") {
                c = ps_node("member", n, 0, "computed", 0); lx_next()
                PS_B[c] = ps_expr_in(); ps_expect("]"); n = c
                continue
            }
            if (PS_v == "(" && allowcall) {
                c = ps_node("call", n, 0, 0, 0)
                ps_args(c)
                if (PS_T[n] == "id" && PS_A[n] == "eval") ps_noteeval()
                n = c
                continue
            }
        } else if (PS_t == "tpl") {
            if (opt) { ps_error("template in optional chain", PS_ln); return n }
            c = ps_node("ttpl", n, 0)
            PS_B[c] = ps_template(1)
            n = c
            continue
        }
        break
    }
    if (opt) return ps_node("chain", n)
    return n
}

function ps_template(tagged,   n) {
    n = ps_node("tpl")
    while (!PS_err) {
        if (PS_t != "tpl") { ps_unexpected(); return n }
        PS_Q[n, PS_N[n]] = PS_v; PS_QV[n, PS_N[n]] = PS_cok; PS_QR[n, PS_N[n]] = PS_raw
        if (!PS_cok && !tagged) ps_error("invalid escape sequence in template", PS_ln)
        if (PS_tail) { lx_next(); break }
        lx_next()
        ps_push(n, ps_expr_in())
        if (!ps_is("}")) { ps_expect("}"); break }
        lx_rescan_template()
    }
    return n
}

function ps_primary() {
    if (PS_t == "id") return ps_primary_id()
    if (PS_t == "p") {
        if (PS_v == "@") return ps_decorated_class(0, 0)
        if (PS_v == "(") return ps_paren()
        if (PS_v == "[") return ps_array()
        if (PS_v == "{") return ps_object()
        if (PS_v == "/" || PS_v == "/=") return ps_regex()
    } else if (PS_t == "tpl") return ps_template(0)
    return ps_literal()
}
function ps_literal(   n) {
    if (PS_t == "num") {
        if (PS_oct && PS_strict) { ps_error("legacy octal literal in strict mode", PS_ln); return 0 }
        n = ps_node("num", PS_v, PS_k); lx_next(); return n
    }
    if (PS_t == "big") { n = ps_node("big", PS_v, PS_k); lx_next(); return n }
    if (PS_t == "str") {
        if (PS_oct && PS_strict) { ps_error("octal escape in strict mode string", PS_ln); return 0 }
        n = ps_node("str", PS_v, substr(LX_src, PS_s, PS_e - PS_s), PS_oct); lx_next(); return n
    }
    ps_unexpected()
    return 0
}
function ps_regex(   n) {
    lx_rescan_regex()
    if (PS_t != "re") return 0
    n = ps_node("re", PS_v, PS_f)
    ps_checkregex(PS_v, PS_f, PS_ln)
    lx_next()
    return n
}
function ps_primary_id() {
    if (!PS_esc) {
        if (PS_v == "this") { lx_next(); ps_fusethis(); return ps_node("this") }
        if (PS_v == "null") { lx_next(); return ps_node("null") }
        if (PS_v == "true") { lx_next(); return ps_node("true") }
        if (PS_v == "false") { lx_next(); return ps_node("false") }
        if (PS_v == "function") return ps_function_expr(0)
        if (PS_v == "class") return ps_class(0, 0)
        if (PS_v == "super") return ps_super()
        if (PS_v == "import") return ps_import_expr()
        if (PS_v == "async") { PS_pidn = ps_primary_async(); if (PS_pidn) return PS_pidn }
    }
    return ps_idref()
}
function ps_idref(   n) {
    if (!ps_chkid(PS_v, PS_esc, "ref")) return 0
    if (PS_v == "arguments") ps_usesargs()
    n = ps_node("id", PS_v)
    lx_next()
    return n
}
# `async` at expression start: function / arrow / call-or-arrow; 0 means plain identifier
function ps_primary_async() {
    ps_peek()
    if (PK_t == "id" && PK_v == "function" && !PK_esc && !PK_nl) { PS_pasync_start = PS_s; lx_next(); return ps_function_expr(1) }
    if (PK_t == "id" && !PK_nl) return ps_async_arrow_id()
    if (PK_t == "p" && PK_v == "(" && !PK_nl) return ps_async_call()
    return 0
}

function ps_paren() {
    PS_pd++
    PD_ln[PS_pd] = PS_ln; PD_sp[PS_pd] = PS_s; PD_ac[PS_pd] = PS_ac; PD_yc[PS_pd] = PS_yc; PD_tr[PS_pd] = 0; PD_hr[PS_pd] = 0
    lx_next()
    PD_lst[PS_pd] = ps_node("seq")
    PS_sk[++PS_sn] = PS_cvd; PS_sk[++PS_sn] = PS_noin
    PS_cvd++; PS_noin = 0
    while (!ps_is(")") && !PS_err) {
        if (ps_is("...")) {
            lx_next()
            ps_push(PD_lst[PS_pd], ps_node("spread", ps_bindtarget()))
            PD_hr[PS_pd] = 1
            if (!ps_is(")")) ps_error("rest parameter must be last", PS_ln)
            break
        }
        ps_push(PD_lst[PS_pd], ps_assign())
        if (ps_is(",")) { lx_next(); if (ps_is(")")) PD_tr[PS_pd] = 1 } else break
    }
    PS_noin = PS_sk[PS_sn--]; PS_cvd = PS_sk[PS_sn--]
    ps_expect(")")
    PD_lst[PS_pd] = ps_paren_end(PS_pd, PD_lst[PS_pd])
    PS_pd--
    return PD_lst[PS_pd+1]
}
function ps_paren_end(d, lst,   n, e) {
    if (PS_err) return lst
    if (ps_is("=>") && !PS_nl) {
        if (PS_ac != PD_ac[d] || PS_yc != PD_yc[d]) { ps_error("await/yield expression in arrow parameters", PD_ln[d]); return lst }
        PS_ci = ""
        n = ps_params_from_list(lst, PD_ln[d])
        if (PS_err) return lst
        return ps_arrow(n, 0, PD_sp[d], PD_ln[d])
    }
    if (PS_N[lst] == 0 || PD_hr[d] || PD_tr[d]) { ps_error("unexpected token ')'", PD_ln[d]); return lst }
    if (PS_ci != "") { ps_error(PS_ci, PS_cil); return lst }
    e = (PS_N[lst] == 1) ? PS_K[lst, 1] : lst
    n = ps_node("paren", e)
    PS_L[n] = PD_ln[d]
    return n
}
# cover list (paren items / async call arguments) -> "params" node of binding patterns
function ps_params_from_list(lst, line,   i, e, params, cnt) {
    params = ps_node("params")
    cnt = PS_N[lst]
    for (i = 1; i <= cnt; i++) {
        e = PS_K[lst, i]
        if (PS_T[e] == "spread" || PS_T[e] == "rest") {
            if (i < cnt || AC_trail[lst]) { ps_error("rest parameter must be last", line); return params }
            PS_T[e] = "rest"
            if (!ps_toarg(PS_A[e], 1)) { ps_error("invalid arrow function parameter", line); return params }
        } else if (!ps_toelem(e, 1)) { ps_error("invalid arrow function parameter", line); return params }
        ps_push(params, e)
    }
    return params
}

function ps_array(   n) {
    n = ps_node("arr")
    lx_next()
    PS_sk[++PS_sn] = PS_noin; PS_sk[++PS_sn] = PS_cvd
    PS_noin = 0; PS_cvd++
    while (!ps_is("]") && !PS_err) {
        if (ps_is(",")) { lx_next(); ps_push(n, ps_node("hole")); continue }
        if (ps_is("...")) {
            lx_next()
            ps_push(n, ps_node("spread", ps_assign()))
            if (ps_is(",")) PS_D[n] = 1
        } else ps_push(n, ps_assign())
        if (!ps_is("]")) { if (!ps_expect(",")) break }
    }
    PS_cvd = PS_sk[PS_sn--]; PS_noin = PS_sk[PS_sn--]
    ps_expect("]")
    return n
}

function ps_object(   n, p) {
    n = ps_node("obj")
    OB_proto[n] = 0
    lx_next()
    PS_sk[++PS_sn] = PS_noin; PS_sk[++PS_sn] = PS_cvd
    PS_noin = 0; PS_cvd++
    while (!ps_is("}") && !PS_err) {
        p = ps_objprop()
        if (PS_C[p] == "proto") {
            if (OB_proto[n] && PS_ci == "") { PS_ci = "duplicate __proto__ property"; PS_cil = PS_ln }
            OB_proto[n] = 1
        } else if (PS_C[p] == "spread" && ps_is(",")) PS_D[n] = 1
        ps_push(n, p)
        if (!ps_is("}")) { if (!ps_expect(",")) break }
    }
    PS_cvd = PS_sk[PS_sn--]; PS_noin = PS_sk[PS_sn--]
    ps_expect("}")
    return n
}

# property key; sets PS_pk (UTF-16 hex), PS_pkc (computed node), PS_pkt, PS_pkname
function ps_propkey(   c) {
    PS_pkc = 0; PS_pk = ""
    if (PS_t == "id") { PS_pkt = "name"; PS_pk = utf16(PS_v); PS_pkname = PS_v; PS_pkesc = PS_esc; lx_next(); return 1 }
    if (PS_t == "str") {
        if (PS_oct && PS_strict) { ps_error("octal escape in strict mode string", PS_ln); return 0 }
        PS_pkt = "str"; PS_pk = PS_v; PS_pkname = utf8(PS_v); lx_next(); return 1
    }
    if (PS_t == "num" || PS_t == "big") {
        if (PS_oct && PS_strict) { ps_error("legacy octal literal in strict mode", PS_ln); return 0 }
        PS_pkt = "num"; PS_pk = ps_numkey(PS_t, PS_v, PS_k); PS_pkname = utf8(PS_pk); lx_next(); return 1
    }
    if (ps_is("[")) {
        lx_next()
        c = ps_assign_in()
        ps_expect("]")
        PS_pkt = "computed"; PS_pkc = c; PS_pk = ""; PS_pkname = ""
        return 1
    }
    if (PS_t == "priv") { PS_pkt = "priv"; PS_pkname = PS_v; PS_pk = utf16(PS_v); lx_next(); return 1 }
    ps_unexpected()
    return 0
}

# object literal property: node "prop": A=key hex, B=value, C=kind, D=computed key
function ps_objprop(   p) {
    p = ps_node("prop", "", 0, "init", 0)
    OP_async[p] = 0; OP_gen[p] = 0; OP_ms[p] = PS_s
    if (ps_is("...")) { lx_next(); PS_C[p] = "spread"; PS_B[p] = ps_assign(); return p }
    ps_objmods(p)
    if (PS_err) return p
    ps_propkey()
    if (PS_err) return p
    PS_A[p] = PS_pk; PS_D[p] = PS_pkc
    OP_kt[p] = PS_pkt; OP_name[p] = PS_pkname; OP_esc[p] = PS_pkesc
    return ps_objprop_val(p)
}
function ps_objmods(p,   mod) {
    if (PS_t == "id" && !PS_esc && (PS_v == "get" || PS_v == "set" || PS_v == "async")) {
        mod = PS_v
        ps_peek()
        if (!(PK_t == "p" && (PK_v == "," || PK_v == ":" || PK_v == "(" || PK_v == "}" || PK_v == "=")) && !(mod == "async" && PK_nl)) {
            lx_next()
            if (mod == "async") OP_async[p] = 1
            else PS_C[p] = mod
        }
    }
    if (ps_is("*")) {
        if (PS_C[p] == "get" || PS_C[p] == "set") {
            ps_error("unexpected token '*'", PS_ln)
            return
        }
        lx_next(); OP_gen[p] = 1
    }
}
function ps_objprop_val(p,   v, f) {
    if (OP_kt[p] == "priv") { ps_error("private name in object literal", PS_ln); return p }
    if (PS_C[p] == "get" || PS_C[p] == "set" || OP_async[p] || OP_gen[p] || ps_is("(")) {
        if (PS_C[p] == "init") PS_C[p] = "method"
        PS_mstart = OP_ms[p]
        PS_B[p] = ps_method(PS_C[p], OP_async[p], OP_gen[p], PS_A[p], PS_D[p])
        return p
    }
    if (ps_is(":")) {
        lx_next()
        PS_B[p] = ps_assign()
        if ((OP_kt[p] == "str" || OP_kt[p] == "name") && PS_A[p] == PS_protohex) PS_C[p] = "proto"
        else if (OP_kt[p] != "computed") ps_setname(PS_B[p], OP_name[p])
        return p
    }
    if (OP_kt[p] != "name") { ps_unexpected(); return p }
    if (!ps_chkid(OP_name[p], OP_esc[p], "ref")) return p
    if (OP_name[p] == "arguments") ps_usesargs()
    v = ps_node("id", OP_name[p])
    if (ps_is("=")) {
        lx_next()
        f = ps_assign_in()
        ps_setname(f, OP_name[p])
        if (PS_ci == "") { PS_ci = "invalid shorthand property initializer"; PS_cil = PS_L[p] }
        PS_B[p] = ps_node("default", v, f); PS_C[p] = "shortinit"
    } else { PS_B[p] = v; PS_C[p] = "short" }
    return p
}

# ------------------------------------------------------------------ functions (slim frames)
function ps_function_expr(isasync,   n) {
    n = ps_fe_head(isasync)
    if (!n) return 0
    ps_fnenter(n); ps_params(n); ps_fnchecks(n); ps_funcbody(n); ps_fnfinish(n)
    ps_chkfnname(n)
    return n
}
function ps_fe_head(isasync,   spos, line, isgen, name, esc, g0, a0, w0, n) {
    spos = isasync ? PS_pasync_start : PS_s
    line = PS_ln
    lx_next()
    isgen = 0
    if (ps_is("*")) { isgen = 1; lx_next() }
    name = ""
    if (PS_t == "id") {
        name = PS_v; esc = PS_esc
        g0 = PS_ingen; a0 = PS_inasync; w0 = PS_awaitres
        PS_ingen = isgen; PS_inasync = isasync; PS_awaitres = PS_module
        if (!ps_chkid(name, esc, "bind")) { PS_ingen = g0; PS_inasync = a0; PS_awaitres = w0; return 0 }
        PS_ingen = g0; PS_inasync = a0; PS_awaitres = w0
        lx_next()
    }
    n = ps_fnnode("function", isasync, isgen, name, spos)
    FN_selfbind[n] = (name != "")
    PS_L[n] = line
    return n
}

function ps_function_decl(isasync, spos, defname,   n) {
    n = ps_fd_head(isasync, spos, defname)
    if (!n) return 0
    ps_fnenter(n); ps_params(n); ps_fnchecks(n); ps_funcbody(n); ps_fnfinish(n)
    ps_chkfnname(n)
    return n
}
function ps_fd_head(isasync, spos, defname,   n, line, name, esc, isgen) {
    line = PS_ln
    lx_next()
    isgen = 0
    if (ps_is("*")) { isgen = 1; lx_next() }
    name = ""
    if (PS_t == "id") {
        name = PS_v; esc = PS_esc
        if (!ps_chkid(name, esc, "bind")) return 0
        lx_next()
    } else if (!defname) { ps_unexpected(); return 0 }
    n = ps_fnnode("function", isasync, isgen, name, spos)
    PS_L[n] = line
    FN_decl[n] = 1
    if (name == "") { FN_name[n] = "default"; FN_bind[n] = "*default*" }
    ps_declfunction(n, name == "" ? "*default*" : name, isasync, isgen)
    return n
}

# object literal / class method.  Returns fn node.  Token is "(".
function ps_method(kind, isasync, isgen, keyhex, computed,   n) {
    n = ps_fnnode(kind, isasync, isgen, computed ? "" : utf8(keyhex), PS_mstart)
    PS_L[n] = PS_ln
    ps_fnenter(n); ps_params(n); ps_fnchecks(n); ps_funcbody(n); ps_fnfinish(n)
    return n
}
function ps_fnenter(n,   kind) {
    kind = FN_kind[n]
    ps_ctxpush()
    PS_fnparent[n] = PS_fn; PS_fn = n
    PS_inasync = FN_async[n]; PS_ingen = FN_gen[n]
    PS_awaitres = PS_module
    PS_infn = 1; PS_nt = 1
    PS_sp = (kind != "function")
    PS_sc = (kind == "derived")
    PS_noargs = 0; PS_inloop = 0; PS_insw = 0; PS_lblbase = PS_nlbl
    PS_noin = 0; PS_cvd = 0; PS_fnkind_top = 0; PS_ci = ""
    sc_push("fn")
}
function ps_fnchecks(n,   kind) {
    kind = FN_kind[n]
    if (kind == "get" && PS_N[FN_params[n]] != 0) ps_error("getter must not have parameters", PS_ln)
    if (kind == "set" && (PS_N[FN_params[n]] != 1 || PS_T[PS_K[FN_params[n], 1]] == "rest")) ps_error("setter must have exactly one parameter", PS_ln)
}

# "{ ... }" function body with directive prologue
function ps_funcbody(n) {
    ps_expect("{")
    FN_body[n] = ps_node("body")
    PS_dirs = 1; PS_oct_seen = 0
    while (!ps_is("}") && PS_t != "eof" && !PS_err) {
        PS_fbs = ps_statement(0)
        ps_push(FN_body[n], PS_fbs)
        if (PS_dirs) ps_dircheck(PS_fbs, n)
    }
    ps_expect("}")
    PS_E[n] = PS_pe
}
function ps_dircheck(s, n,   raw) {
    if (PS_T[s] == "expr" && PS_T[PS_A[s]] == "str") {
        raw = PS_B[PS_A[s]]
        if (raw == "\"use strict\"" || raw == "'use strict'") ps_usestrict(n, PS_L[s], PS_oct_seen)
        else if (PS_C[PS_A[s]]) PS_oct_seen = 1
    } else PS_dirs = 0
}

function ps_arrow(params, isasync, spos, line,   n) {
    if (PS_nl) { ps_error("line terminator before '=>'", line); return params }
    lx_next()
    n = ps_arrow_enter(params, isasync, spos, line)
    ps_arrow_body(n)
    return n
}
function ps_arrow_enter(params, isasync, spos, line,   n) {
    n = ps_fnnode("arrow", isasync, 0, "", spos)
    PS_L[n] = line
    FN_params[n] = params
    ps_ctxpush()
    PS_fnparent[n] = PS_fn; PS_fn = n
    PS_inasync = isasync; PS_ingen = 0
    PS_awaitres = PS_module
    PS_infn = 1
    PS_inloop = 0; PS_insw = 0; PS_lblbase = PS_nlbl
    PS_noin = CX_noin[CX_d]; PS_cvd = 0; PS_fnkind_top = 0; PS_ci = ""
    sc_push("fn")
    ps_params_done(n, params)
    return n
}
function ps_arrow_body(n,   i) {
    if (ps_is("{")) ps_funcbody(n)
    else {
        FN_expr[n] = 1
        FN_body[n] = ps_assign()
        PS_E[n] = PS_pe
    }
    for (i = 1; i <= FP_n[n]; i++) ps_chkstrictname(FP_name[n, i])
    ps_fnfinish(n)
}

function ps_async_call(   sp, line, call, ac0, yc0, awc0, i, e) {
    sp = PS_s; line = PS_ln
    call = ps_node("call", ps_node("id", "async"), 0, 0, 0)
    lx_next()
    ac0 = PS_ac; yc0 = PS_yc; awc0 = PS_awc
    PS_sk[++PS_sn] = PS_cvd; PS_cvd++
    ps_args_cover(call)
    PS_cvd = PS_sk[PS_sn--]
    if (PS_err) return call
    if (ps_is("=>") && !PS_nl) {
        if (PS_ac != ac0 || PS_yc != yc0 || PS_awc != awc0) { ps_error("await/yield in async arrow parameters", line); return call }
        PS_ci = ""
        e = ps_params_from_list(call, line)
        if (PS_err) return call
        return ps_arrow(e, 1, sp, line)
    }
    if (PS_ci != "") ps_error(PS_ci, PS_cil)
    return call
}

# ------------------------------------------------------------------ binding patterns (slim)
function ps_bindelem(   t, d) {
    t = ps_bindtarget()
    if (!ps_is("=")) return t
    d = ps_node("default", t, 0)
    lx_next()
    PS_B[d] = ps_assign_in()
    if (PS_T[t] == "id") ps_setname(PS_B[d], PS_A[t])
    return d
}
function ps_bind_array(   n) {
    lx_next()
    n = ps_node("arrpat")
    while (!ps_is("]") && !PS_err) {
        if (ps_is(",")) { lx_next(); ps_push(n, ps_node("hole")); continue }
        if (ps_is("...")) {
            lx_next()
            ps_push(n, ps_node("rest", ps_bindtarget()))
            if (!ps_is("]")) { ps_error("rest element must be last", PS_ln); return n }
            break
        }
        ps_push(n, ps_bindelem())
        if (!ps_is("]")) { if (!ps_expect(",")) break }
    }
    ps_expect("]")
    return n
}
function ps_bind_object(   n, p) {
    lx_next()
    n = ps_node("objpat")
    while (!ps_is("}") && !PS_err) {
        if (ps_is("...")) {
            lx_next()
            if (PS_t != "id") { ps_unexpected(); return n }
            ps_push(n, ps_node("rest", ps_bindtarget()))
            if (!ps_is("}")) { ps_error("rest element must be last", PS_ln); return n }
            break
        }
        p = ps_node("pprop", "", 0, 0, 0)
        ps_propkey()
        if (PS_err) return n
        PS_A[p] = PS_pk; PS_D[p] = PS_pkc
        ps_bind_prop(p, PS_pkt, PS_pkname, PS_pkesc)
        ps_push(n, p)
        if (!ps_is("}")) { if (!ps_expect(",")) break }
    }
    ps_expect("}")
    return n
}
function ps_bind_prop(p, kt, kname, kesc,   t, v) {
    if (kt == "priv") { ps_unexpected(); return }
    if (ps_is(":")) { lx_next(); PS_B[p] = ps_bindelem(); return }
    if (kt != "name") { ps_unexpected(); return }
    if (!ps_chkid(kname, kesc, "bind")) return
    t = ps_node("id", kname)
    if (ps_is("=")) {
        lx_next()
        v = ps_assign_in()
        ps_setname(v, kname)
        t = ps_node("default", t, v)
    }
    PS_B[p] = t
}

# ------------------------------------------------------------------ statements (slim)
function ps_stmtitem() { return ps_statement(0) }

# ctx: 0 statement-list item  1 sub-statement  2 if-body  3 label body (declaration ok)
function ps_statement(ctx,   v, n) {
    if (PS_t == "p") {
        if (PS_v == "@") {
            if (ctx != 0) { ps_error("class declaration not allowed in statement position", PS_ln); return 0 }
            return ps_decorated_class(1, 0)
        }
        if (PS_v == "{") return ps_block()
        if (PS_v == ";") { lx_next(); return ps_node("empty") }
    } else if (PS_t == "id" && !PS_esc) {
        v = PS_v
        if (v == "var") return ps_vardecl_stmt("var")
        if (v == "if") return ps_if()
        if (v == "for") return ps_for()
        if (v == "while") return ps_while()
        if (v == "do") return ps_dowhile()
        if (v == "return") return ps_return()
        if (v == "break" || v == "continue") return ps_breakcont(v)
        if (v == "throw") return ps_throw()
        if (v == "try") return ps_try()
        if (v == "switch") return ps_switch()
        if (v == "with") return ps_with()
        if (v == "debugger") { lx_next(); ps_semi(); return ps_node("empty") }
        if (v == "function") {
            if (ctx == 1) { ps_error("function declaration not allowed in statement position", PS_ln); return 0 }
            if (ctx == 2) return ps_ifbody_function()
            if (ctx == 3 && PS_strict) { ps_error("labelled function declaration in strict mode", PS_ln); return 0 }
            ps_peek()
            if (ctx == 3 && PK_t == "p" && PK_v == "*") { ps_error("labelled generator declaration", PS_ln); return 0 }
            return ps_function_decl(0, PS_s, 0)
        }
        if (v == "class") {
            if (ctx != 0) { ps_error("class declaration not allowed in statement position", PS_ln); return 0 }
            return ps_class(1, 0)
        }
        if (v == "const") {
            if (ctx != 0) { ps_error("lexical declaration not allowed in statement position", PS_ln); return 0 }
            return ps_vardecl_stmt("const")
        }
        if (v == "let") { if (ps_letdecl(ctx)) return ps_vardecl_stmt("let") }
        if ((v == "using" || v == "await") && ps_using_kind(0) != "") {
            if (ctx != 0 || SC_type[SC_cur] == "switch" || (SC_cur == 1 && !PS_module)) {
                ps_error("using declaration is not allowed here", PS_ln); return 0
            }
            return ps_using_stmt(ps_using_kind(0))
        }
        if (v == "async") {
            ps_peek()
            if (PK_t == "id" && PK_v == "function" && !PK_esc && !PK_nl) {
                if (ctx != 0) { ps_error("async function declaration not allowed in statement position", PS_ln); return 0 }
                PS_pasync_start = PS_s
                n = PS_s
                lx_next()
                return ps_function_decl(1, n, 0)
            }
        }
        if (v == "import") {
            ps_peek()
            if (!(PK_t == "p" && (PK_v == "(" || PK_v == "."))) {
                if (ctx != 0 || !ps_module_top()) { ps_error("import declaration only allowed at module top level", PS_ln); return 0 }
                return ps_import_decl()
            }
        }
        if (v == "export") {
            if (ctx != 0 || !ps_module_top()) { ps_error("export declaration only allowed at module top level", PS_ln); return 0 }
            return ps_export_decl()
        }
        if (v == "arguments" && PS_noargs) {
            ps_peek()
            if (PK_t == "p" && PK_v == ":") { lx_next(); return ps_labeled(v, ctx) }
        }
    }
    n = ps_assign()
    if (PS_t == "p" && PS_v == ",") n = ps_expr_seq(n)
    if (PS_err) return n
    if (PS_T[n] == "id" && ps_is(":")) return ps_labeled(PS_A[n], ctx)
    ps_semi()
    v = ps_node("expr", n)
    PS_L[v] = PS_L[n]
    return v
}

function ps_block(   n) {
    ps_expect("{")
    if (ps_is("}")) {
        lx_next()
        if (!PS_emptyblock) {
            PS_emptyblock = ps_node("block")
            PS_T[PS_emptyblock] = "block"; PS_N[PS_emptyblock] = 0; PS_DL[PS_emptyblock] = 0
        }
        return PS_emptyblock
    }
    n = ps_node("block")
    sc_push("block")
    while (!ps_is("}") && PS_t != "eof" && !PS_err) ps_push(n, ps_statement(0))
    PS_DL[n] = sc_pop()
    ps_expect("}")
    return n
}

function ps_vardecls(kind, forhead,   n, d) {
    n = ps_node("var", kind)
    while (!PS_err) {
        if ((kind == "using" || kind == "awaitusing") && PS_t != "id") {
            ps_error("using binding must be an identifier", PS_ln); return n
        }
        d = ps_node("decl", ps_bindtarget(), 0)
        if (ps_is("=")) {
            lx_next()
            PS_B[d] = ps_assign()
            if (PS_T[PS_A[d]] == "id") ps_setname(PS_B[d], PS_A[PS_A[d]])
        } else if (!forhead) {
            if (kind == "const" || kind == "using" || kind == "awaitusing") { ps_error("missing initializer in lexical declaration", PS_ln); return n }
            if (PS_T[PS_A[d]] != "id") { ps_error("missing initializer in destructuring declaration", PS_ln); return n }
        }
        ps_push(n, d)
        if (!ps_eat(",")) break
    }
    return n
}
function ps_vardecl_stmt(kind,   n, line) {
    line = PS_ln
    lx_next()
    n = ps_vardecls(kind, 0)
    PS_L[n] = line
    ps_declvarnode(n, 0)
    ps_semi()
    return n
}

function ps_if(   n) {
    n = ps_node("if", 0, 0, 0)
    lx_next()
    ps_expect("(")
    PS_A[n] = ps_expr_in()
    ps_expect(")")
    PS_B[n] = ps_statement(2)
    if (ps_isid("else")) { lx_next(); PS_C[n] = ps_statement(2) }
    return n
}
function ps_while(   n) {
    n = ps_node("while", 0, 0)
    lx_next()
    ps_expect("(")
    PS_A[n] = ps_expr_in()
    ps_expect(")")
    PS_inloop++
    PS_B[n] = ps_statement(1)
    PS_inloop--
    return n
}
function ps_dowhile(   n) {
    n = ps_node("do", 0, 0)
    lx_next()
    PS_inloop++
    PS_A[n] = ps_statement(1)
    PS_inloop--
    if (!ps_expectid("while")) return n
    ps_expect("(")
    PS_B[n] = ps_expr_in()
    ps_expect(")")
    ps_eat(";")
    return n
}
function ps_with(   n) {
    n = ps_node("with", 0, 0)
    if (PS_strict) { ps_error("'with' in strict mode", PS_ln); return n }
    lx_next()
    ps_expect("(")
    PS_A[n] = ps_expr_in()
    ps_expect(")")
    PS_B[n] = ps_statement(1)
    return n
}

function ps_for(   n) {
    n = ps_for_head()
    if (!n) return 0
    PS_inloop++
    if (PS_T[n] == "for") PS_D[n] = ps_statement(1)
    else PS_C[n] = ps_statement(1)
    PS_inloop--
    PS_DL[n] = FR_pushed[n] ? sc_pop() : 0
    PS_clo[n] = (PS_clocnt != FR_clo0[n])
    return n
}
function ps_for_head(   line, isawait, n, init, test, update, kind, vn, pushed, clo0, isof, isin, t, startasync, left, cv0, right, i, d0) {
    line = PS_ln
    lx_next()
    isawait = 0
    if (ps_isid("await")) {
        if (!PS_inasync) { ps_error("for await outside async function", line); return 0 }
        isawait = 1
        if (PS_fnkind_top) PS_hastla = 1
        lx_next()
    }
    if (!ps_expect("(")) return 0
    clo0 = PS_clocnt
    pushed = 0; init = 0; vn = 0; isof = 0; isin = 0
    if (ps_is(";")) {
        if (isawait) { ps_error("for await requires 'of'", line); return 0 }
    } else {
        kind = ""
        if (PS_t == "id" && !PS_esc) {
            if (PS_v == "using" || PS_v == "await") kind = ps_using_kind(1)
            if (PS_v == "var" || PS_v == "const") kind = PS_v
            else if (PS_v == "let") {
                ps_peek()
                if ((PK_t == "id" && !(PK_v == "in" && !PK_esc)) || (PK_t == "p" && (PK_v == "[" || PK_v == "{"))) kind = "let"
            }
        }
        if (kind != "") {
            if (kind != "var") { sc_push("for"); pushed = 1 }
            if (kind == "awaitusing") lx_next()
            lx_next()
            PS_noin = 1
            vn = ps_vardecls(kind, 1)
            PS_noin = 0
            PS_L[vn] = line
            isof = ps_isid("of"); isin = ps_isid("in")
            if (PS_err) return 0
            if (isof || isin) {
                if (isin && (kind == "using" || kind == "awaitusing")) { ps_error("using declaration in for-in", line); return 0 }
                if (PS_N[vn] != 1) { ps_error("invalid for-" (isof ? "of" : "in") " declaration", line); return 0 }
                d0 = PS_K[vn, 1]
                if (PS_B[d0]) {
                    if (isof || PS_strict || kind != "var" || PS_T[PS_A[d0]] != "id") { ps_error("for-" (isof ? "of" : "in") " loop variable declaration may not have an initializer", line); return 0 }
                }
                ps_declvarnode(vn, isof)
                left = vn
            } else {
                if (isawait) { ps_error("for await requires 'of'", line); return 0 }
                for (i = 1; i <= PS_N[vn]; i++) {
                    d0 = PS_K[vn, i]
                    if (!PS_B[d0] && (kind == "const" || kind == "using" || kind == "awaitusing" || PS_T[PS_A[d0]] != "id")) { ps_error("missing initializer in declaration", line); return 0 }
                }
                ps_declvarnode(vn, 0)
                init = vn
            }
        } else {
            startasync = (PS_t == "id" && PS_v == "async" && !PS_esc)
            t = (PS_t == "id" && PS_v == "let" && !PS_esc)
            PS_noin = 1
            cv0 = PS_cvd; PS_cvd = 1
            init = ps_expr()
            PS_cvd = cv0
            PS_noin = 0
            isof = ps_isid("of"); isin = ps_isid("in")
            if (isof || isin) {
                if (isof && t) { ps_error("for-of left-hand side may not start with 'let'", line); return 0 }
                if (isof && startasync && !isawait && PS_T[init] == "id" && PS_A[init] == "async") { ps_error("for (async of ...) is not allowed", line); return 0 }
                if (PS_T[init] == "arr" || PS_T[init] == "obj") {
                    if (!ps_topattern(init, 0)) { ps_error("invalid destructuring assignment target", line); return 0 }
                    PS_ci = ""
                } else if (!ps_simpletarget(init)) { ps_error("invalid for-" (isof ? "of" : "in") " left-hand side", line); return 0 }
                left = init
            } else {
                if (PS_ci != "") { ps_error(PS_ci, PS_cil); return 0 }
                if (isawait) { ps_error("for await requires 'of'", line); return 0 }
            }
        }
    }
    if (isof || isin) {
        if (isin && isawait) { ps_error("for await requires 'of'", line); return 0 }
        lx_next()
        if (isof) right = ps_assign_in()
        else right = ps_expr_in()
        ps_expect(")")
        n = ps_node(isof ? "forof" : "forin", left, right, 0, isawait)
    } else {
        ps_expect(";")
        test = 0; update = 0
        if (!ps_is(";")) test = ps_expr_in()
        ps_expect(";")
        if (!ps_is(")")) update = ps_expr_in()
        ps_expect(")")
        n = ps_node("for", init, test, update, 0)
    }
    PS_L[n] = line
    FR_pushed[n] = pushed; FR_clo0[n] = clo0
    return n
}

function ps_try(   n) {
    n = ps_node("try", 0, 0, 0, 0)
    PS_DL[n] = 0
    lx_next()
    PS_A[n] = ps_block()
    if (ps_isid("catch")) ps_try_catch(n)
    if (ps_isid("finally")) { lx_next(); PS_D[n] = ps_block() }
    if (!PS_C[n] && !PS_D[n] && !PS_err) ps_error("missing catch or finally after try", PS_L[n])
    return n
}
function ps_try_catch(n,   name, c) {
    lx_next()
    sc_push("catch")
    if (ps_eat("(")) {
        if (PS_t == "id") {
            name = PS_v
            if (!ps_chkid(name, PS_esc, "bind")) return
            PS_B[n] = ps_node("id", name)
            SC_cp[SC_cur, name] = 1; sc_touch(SC_cur, name)
            lx_next()
        } else {
            PS_B[n] = ps_bindtarget()
            ps_declpattern(PS_B[n], "catch")
        }
        ps_expect(")")
    }
    c = ps_node("block")
    PS_C[n] = c
    ps_expect("{")
    while (!ps_is("}") && PS_t != "eof" && !PS_err) ps_push(c, ps_statement(0))
    PS_DL[n] = sc_pop()
    ps_expect("}")
}

function ps_switch(   n, c) {
    n = ps_node("switch", 0)
    SW_def[n] = 0
    lx_next()
    ps_expect("(")
    PS_A[n] = ps_expr_in()
    ps_expect(")")
    ps_expect("{")
    sc_push("switch")
    PS_insw++
    while (!ps_is("}") && PS_t != "eof" && !PS_err) {
        c = ps_node("case", 0)
        if (ps_isid("case")) { lx_next(); PS_A[c] = ps_expr_in() }
        else if (ps_isid("default")) {
            if (SW_def[n]) { ps_error("duplicate default clause", PS_ln); break }
            SW_def[n] = 1; lx_next()
        } else { ps_unexpected(); break }
        ps_expect(":")
        while (!ps_is("}") && !ps_isid("case") && !ps_isid("default") && PS_t != "eof" && !PS_err) ps_push(c, ps_statement(0))
        ps_push(n, c)
    }
    PS_insw--
    PS_DL[n] = sc_pop()
    ps_expect("}")
    return n
}

function ps_labeled(label, ctx,   idx, t, j) {
    for (j = PS_lblbase + 1; j <= PS_nlbl; j++) if (PS_lbl[j] == label) { ps_error("duplicate label '" label "'", PS_ln); return 0 }
    lx_next()
    idx = ++PS_nlbl
    PS_lbl[idx] = label
    t = "other"
    if (PS_t == "id" && !PS_esc && (PS_v == "for" || PS_v == "while" || PS_v == "do")) t = "loop"
    else if (PS_t == "id" && !(PS_v in PS_rsv)) {
        ps_peek()
        if (PK_t == "p" && PK_v == ":") t = "pending"
    }
    PS_lbltype[idx] = t
    if (t != "pending") for (j = idx - 1; j > PS_lblbase && PS_lbltype[j] == "pending"; j--) PS_lbltype[j] = t
    j = ps_statement((ctx == 0 || ctx == 3) ? 3 : 1)
    PS_nlbl = idx - 1
    t = ps_node("labeled", label, j)
    return t
}

# ------------------------------------------------------------------ classes (slim)
# Decorators use a restricted member/call grammar unless parenthesized.
function ps_decorator_list(   list, e, call) {
    list = ps_node("decorators")
    while (ps_eat("@") && !PS_err) {
        if (ps_is("(")) e = ps_paren()
        else {
            if (PS_t != "id") { ps_unexpected(); break }
            e = ps_idref()
            while (ps_eat(".")) e = ps_member_name(e, 0)
            if (ps_is("(")) { call = ps_node("call", e, 0, 0, 0); ps_args(call); e = call }
        }
        ps_push(list, e)
    }
    return list
}
function ps_decorators_attach(n, list,   i) {
    DC_n[n] = PS_N[list]
    for (i = 1; i <= PS_N[list]; i++) DC_expr[n, i] = PS_K[list, i]
}
function ps_decorated_class(isdecl, defname,   list, n, start, line) {
    start = PS_s; line = PS_ln
    list = ps_decorator_list()
    if (!ps_isid("class")) { ps_unexpected(); return 0 }
    n = ps_class(isdecl, defname)
    if (n) { ps_decorators_attach(n, list); PS_S[n] = start; PS_L[n] = line }
    return n
}
function ps_class(isdecl, defname,   n) {
    n = ps_class_head(isdecl, defname)
    if (!n) return 0
    ps_class_body(n)
    ps_class_end(n)
    return n
}
function ps_class_head(isdecl, defname,   n, line, spos, name, esc, strict0) {
    line = PS_ln; spos = PS_s
    lx_next()
    strict0 = PS_strict; PS_strict = 1
    name = ""
    if (PS_t == "id" && !ps_isid("extends")) {
        name = PS_v; esc = PS_esc
        if (!ps_chkid(name, esc, "bind")) { PS_strict = strict0; return 0 }
        lx_next()
    } else if (isdecl && !defname) { ps_unexpected(); PS_strict = strict0; return 0 }
    n = ps_node("class", name, 0, 0, 0)
    PS_L[n] = line; PS_S[n] = spos
    CL_decl[n] = isdecl; CL_bind[n] = (name == "" ? "*default*" : name); CL_inferred[n] = (defname && name == "") ? "default" : ""; CL_np[n] = 0
    CL_strict0[n] = strict0; CL_ctorseen[n] = 0; CL_derived[n] = 0
    PS_clocnt++
    if (isdecl) {
        PS_strict = strict0
        sc_decllex("class", CL_bind[n], n)
        PS_strict = 1
    }
    if (ps_isid("extends")) {
        lx_next(); PS_B[n] = ps_lhs(); CL_derived[n] = 1
        if (ps_isarrow(PS_B[n])) { ps_error("unexpected arrow function in class heritage", PS_ln); return n }
    }
    ps_expect("{")
    PC_d++; PC_nn[PC_d] = 0; PC_nu[PC_d] = 0
    return n
}
function ps_class_body(n,   m) {
    while (!ps_is("}") && PS_t != "eof" && !PS_err) {
        if (ps_eat(";")) continue
        m = ps_class_member(n)
        if (m) ps_push(n, m)
    }
}
function ps_class_end(n,   cctor, name) {
    ps_privend(n)
    PS_E[n] = PS_e
    ps_expect("}")
    PS_E[n] = PS_pe
    PS_strict = CL_strict0[n]
    name = PS_A[n]
    cctor = PS_C[n]
    if (!cctor) {
        cctor = ps_fnnode(CL_derived[n] ? "derived" : "class", 0, 0, name, PS_S[n])
        FN_default[cctor] = 1; FN_params[cctor] = ps_node("params"); FN_body[cctor] = ps_node("body")
        FN_strict[cctor] = 1; PS_L[cctor] = PS_L[n]
    }
    FN_name[cctor] = name
    PS_S[cctor] = PS_S[n]; PS_E[cctor] = PS_E[n]
    PS_C[n] = cctor
}
function ps_class_member(n,   m, dec, accflag) {
    dec = 0
    if (ps_is("@")) dec = ps_decorator_list()
    m = ps_node("cmem", "", 0, "method", 0)
    if (dec) ps_decorators_attach(m, dec)
    CM_static[m] = 0; CM_priv[m] = ""; CX_async[m] = 0; CX_gen[m] = 0; CX_ms[m] = PS_s
    if (ps_isid("static")) {
        ps_peek()
        if (PK_t == "p" && PK_v == "{") {
            if (dec) { ps_error("static blocks cannot be decorated", PS_ln); return 0 }
            lx_next(); return ps_static_block()
        }
        if (!(PK_t == "p" && (PK_v == "(" || PK_v == "=" || PK_v == ";" || PK_v == "}"))) { CM_static[m] = 1; lx_next(); CX_ms[m] = PS_s }
    }
    accflag = 0
    if (ps_isid("accessor")) {
        ps_peek()
        if (!PK_nl && PK_t != "eof" && !(PK_t == "p" && (PK_v == "(" || PK_v == "=" || PK_v == ";" || PK_v == "}"))) {
            accflag = 1; lx_next()
        }
    }
    if (!accflag) ps_class_mods(m)
    ps_propkey()
    if (PS_err) return 0
    PS_A[m] = PS_pk; PS_D[m] = PS_pkc; CX_kt[m] = PS_pkt; CX_name[m] = PS_pkname
    if (ps_is("(")) {
        if (accflag) { ps_unexpected(); return 0 }
        return ps_class_method(n, m)
    }
    m = ps_class_field(m)
    if (accflag && m) PS_C[m] = "accessor"
    return m
}
function ps_class_mods(m,   mod) {
    if (PS_t == "id" && !PS_esc && (PS_v == "async" || PS_v == "get" || PS_v == "set")) {
        mod = PS_v
        ps_peek()
        if (!(PK_t == "p" && (PK_v == "(" || PK_v == "=" || PK_v == ";" || PK_v == "}")) && !(mod == "async" && PK_nl) && !((mod == "get" || mod == "set") && PK_t == "p" && PK_v == "*") && PK_t != "eof") {
            lx_next()
            if (mod == "async") CX_async[m] = 1
            else PS_C[m] = mod
        }
    }
    if (ps_is("*")) { lx_next(); CX_gen[m] = 1 }
}
function ps_class_method(n, m,   f, ctorflag, kt) {
    kt = CX_kt[m]
    ctorflag = (!CM_static[m] && kt != "computed" && kt != "priv" && utf8(PS_A[m]) == "constructor")
    if (kt == "priv") ps_privdecl(CX_name[m], PS_C[m] == "method" ? "other" : PS_C[m], CM_static[m])
    if (CM_static[m] && kt != "computed" && kt != "priv" && utf8(PS_A[m]) == "prototype") { ps_error("classes may not have a static property named 'prototype'", PS_ln); return 0 }
    PS_mstart = CX_ms[m]
    if (ctorflag) {
        if (DC_n[m]) { ps_error("class constructor cannot be decorated", PS_ln); return 0 }
        if (PS_C[m] != "method" || CX_async[m] || CX_gen[m]) { ps_error("class constructor may not be an accessor, generator or async", PS_ln); return 0 }
        if (CL_ctorseen[n]) { ps_error("a class may only have one constructor", PS_ln); return 0 }
        CL_ctorseen[n] = 1
        PS_C[n] = ps_method(CL_derived[n] ? "derived" : "class", 0, 0, PS_A[m], 0)
        return 0
    }
    f = ps_method(PS_C[m], CX_async[m], CX_gen[m], PS_A[m], PS_D[m])
    PS_B[m] = f
    if (kt == "priv") { CM_priv[m] = CX_name[m]; PS_A[m] = ""; FN_name[f] = "#" CX_name[m] }
    return m
}
function ps_class_field(m,   f, kn, kt) {
    kt = CX_kt[m]
    kn = (kt == "computed" || kt == "priv") ? "" : utf8(PS_A[m])
    if (PS_C[m] != "method" || CX_async[m] || CX_gen[m]) { ps_unexpected(); return 0 }
    if (kt != "computed" && kt != "priv" && (kn == "constructor" || (CM_static[m] && kn == "prototype"))) { ps_error("invalid field name '" kn "'", PS_ln); return 0 }
    if (kt == "priv") ps_privdecl(CX_name[m], "other", CM_static[m])
    PS_C[m] = "field"
    if (ps_is("=")) {
        lx_next()
        f = ps_field_init(CX_ms[m])
        PS_B[m] = f
        if (kt != "computed") ps_setname(FN_body[f], kt == "priv" ? "#" CX_name[m] : kn)
    }
    ps_semi()
    if (kt == "priv") { CM_priv[m] = CX_name[m]; PS_A[m] = "" }
    return m
}

function ps_declvarnode(n, forof,   i, kind) {
    kind = PS_A[n]
    PS_forofvar = forof
    for (i = 1; i <= PS_N[n]; i++) ps_declpattern(PS_A[PS_K[n, i]], (kind == "using" || kind == "awaitusing") ? "const" : kind)
    PS_forofvar = 0
    if (kind == "using" || kind == "awaitusing") {
        DL_using[SC_dl[SC_cur]] = (kind == "awaitusing" ? 2 : (DL_using[SC_dl[SC_cur]] ? DL_using[SC_dl[SC_cur]] : 1))
        if (kind == "awaitusing" && PS_fnkind_top) PS_hastla = 1
    }
}

# Recognize contextual declarations without consuming the current token.
function ps_using_kind(forhead,   kind) {
    kind = ""
    lx_save(89)
    if (ps_isid("await") && PS_inasync) {
        lx_next()
        if (!PS_nl && ps_isid("using")) kind = "awaitusing"
    } else if (ps_isid("using")) kind = "using"
    if (kind != "") {
        lx_next()
        if (PS_nl || PS_t != "id" || ps_isid("in") || ps_isid("instanceof")) kind = ""
        else if (forhead && kind == "using" && ps_isid("of")) {
            # `using of iterable` assigns to using; `using of = expr`
            # instead declares a resource whose binding name is of.
            lx_next()
            if (!ps_is("=")) kind = ""
        }
    }
    lx_restore(89)
    return kind
}
function ps_using_stmt(kind,   n, line) {
    line = PS_ln
    if (kind == "awaitusing") lx_next()
    lx_next()
    n = ps_vardecls(kind, 0)
    PS_L[n] = line
    ps_declvarnode(n, 0)
    ps_semi()
    return n
}
