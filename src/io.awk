# The service inherits stdin. Neither source text nor filenames enter a shell.
function io_init(    i,c) {
    for (i=0;i<256;i++) {
        c=sprintf("%c",i)
        ord[c]=i
        Octet[c]=sprintf("%02x",i)
        Byte[Octet[c]]=c
    }
    HostCmd="exec jsawk-host"
    if ((HostCmd | getline FIFO) != 1 || FIFO !~ /^\//) fatal("cannot start jsawk-host")
    ReplyFIFO=FIFO ".reply"
    # Pair the endpoints before processing anything that may exit early.
    printf "%s","" > FIFO
}
function hex(s,   i,r) {
    for (i=1;i<=length(s);i++) r=r Octet[substr(s,i,1)]
    return r
}
function unhex(s,   i,r) {
    for (i=1;i<=length(s);i+=2) r=r Byte[substr(s,i,2)]
    return r
}
function hexnum(s,   i,r) {
    s=tolower(s)
    for (i=1;i<=length(s);i++) r=r*16+index("0123456789abcdef",substr(s,i,1))-1
    return r+0
}
function host_request(request,   reply,extra) {
    print request > FIFO
    fflush(FIFO)
    if ((getline reply < ReplyFIFO) != 1) fatal("host disconnected")
    # Wait for the writer to close before re-opening for the next request.
    # Otherwise the next read may join this writer and see premature EOF.
    if ((getline extra < ReplyFIFO) != 0) fatal("invalid host framing")
    close(ReplyFIFO)
    host_error=""
    if (substr(reply,1,4)=="ERR\t") { host_error=substr(reply,5); return "" }
    if (substr(reply,1,3)!="OK\t") fatal("malformed host response")
    return substr(reply,4)
}
function read_bytes(path,   data) {
    data=host_request("READ\t" hex(path))
    return unhex(data)
}
function output(sid) {
    if (Events!="") print str_hex(sid) > Events
    print text(sid)
    fflush()
}
