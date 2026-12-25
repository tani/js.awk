# Byte tables and raw file input shared by the manifest, events and services.
function io_init(    i,c) {
    for (i=0;i<256;i++) {
        c=sprintf("%c",i)
        ord[c]=i
        Octet[c]=sprintf("%02x",i)
        Byte[Octet[c]]=c
    }
}
function hex(s,    i,r) {
    for (i=1;i<=length(s);i++) r=r Octet[substr(s,i,1)]
    return r
}
function unhex(s,    i,r) {
    for (i=1;i<=length(s);i+=2) r=r Byte[substr(s,i,2)]
    return r
}
function hexnum(s,    i,r) {
    s=tolower(s)
    for (i=1;i<=length(s);i++) r=r*16+index("0123456789abcdef",substr(s,i,1))-1
    return r+0
}
# Pure-AWK directory probe: a directory can traverse to /dev/null (getline
# returns 0 on the empty /dev/null); a regular file or missing path cannot
# traverse through a non-directory component (getline returns -1).
function io_isdir(path,    probe,i,x,r) {
    if (path == "") return 0
    probe = path "/"
    for (i = 0; i < 64; i++) probe = probe "../"
    probe = probe "dev/null"
    r = (getline x < probe)
    close(probe)
    return r >= 0
}
# Read a whole file (or stdin when path is empty) as raw bytes in pure AWK.
# RS is switched to a non-text separator so NUL, CR and final-LF presence are
# preserved verbatim; chunks are rejoined with that separator.
function read_bytes(path,    oldrs,line,data,first,rc,c,cand,whole) {
    if (path != "" && io_isdir(path)) {
        host_error = "Is a directory"
        return ""
    }
    oldrs = RS
    RS = "\001"
    data = ""
    first = 1
    if (path == "") {
        while ((rc = getline line) > 0) {
            if (!first) data = data "\001"
            data = data line
            first = 0
        }
        RS = oldrs
        if (rc < 0) { host_error = "cannot read stdin"; return "" }
        host_error = ""
        return data
    }
    while ((rc = getline line < path) > 0) {
        if (!first) data = data "\001"
        data = data line
        first = 0
    }
    if (rc < 0) {
        RS = oldrs
        host_error = "cannot read " path
        return ""
    }
    close(path)
    # A single-character RS drops a separator immediately before EOF. Detect
    # one by reading the file with a separator byte absent from the payload.
    for (c = 2; c < 32; c++) {
        whole = sprintf("%c", c)
        if (index(data, whole) == 0) { cand = whole; break }
    }
    if (cand != "") {
        RS = cand
        rc = getline whole < path
        close(path)
        RS = oldrs
        if (rc > 0 && substr(whole, length(whole), 1) == "\001") data = data "\001"
    } else {
        RS = oldrs
    }
    host_error = ""
    return data
}
function output(sid) {
    if (Events!="") print str_hex(sid) > Events
    print text(sid)
    fflush()
}
