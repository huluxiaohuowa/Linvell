import Foundation
import Darwin

public enum SSHConfig {
    public static func hosts(at config: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ssh/config")) -> [String] {
        var visited = Set<String>(),hosts = Set<String>()
        func read(_ file: URL,depth: Int) {
            guard depth < 12,visited.insert(file.path).inserted,let text = try? String(contentsOf:file,encoding:.utf8) else { return }
            for line in text.components(separatedBy:.newlines) {
                let words = tokens(line)
                guard let key = words.first?.lowercased() else { continue }
                if key == "host" {
                    for host in words.dropFirst() where validAlias(host) && !host.contains("*") && !host.contains("?") && !host.hasPrefix("!") { hosts.insert(host) }
                } else if key == "include" {
                    for name in words.dropFirst() {
                        let expanded = (name as NSString).expandingTildeInPath
                        let pattern = expanded.hasPrefix("/") ? expanded : config.deletingLastPathComponent().appendingPathComponent(expanded).path
                        var result = glob_t()
                        if glob(pattern,0,nil,&result) == 0,let paths = result.gl_pathv {
                            for index in 0..<Int(result.gl_pathc) { if let path = paths[index] { read(URL(fileURLWithPath:String(cString:path)),depth:depth+1) } }
                        }
                        globfree(&result)
                    }
                }
            }
        }
        read(config,depth:0)
        return hosts.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }
    public static func validAlias(_ value: String) -> Bool {
        !value.isEmpty && !value.hasPrefix("-") && value.utf8.count <= 255 && value.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) || "._-@:*?!".unicodeScalars.contains($0) }
    }
    public static func tokens(_ line: String) -> [String] {
        var result: [String] = [],word = "",quote: Character?,escaped = false
        for c in line {
            if escaped { word.append(c); escaped = false; continue }
            if c == "\\" { escaped = true; continue }
            if let q = quote { if c == q { quote = nil } else { word.append(c) }; continue }
            if c == "\"" || c == "'" { quote = c; continue }
            if c == "#" { break }
            if c.isWhitespace || c == "=" { if !word.isEmpty { result.append(word); word = "" } }
            else { word.append(c) }
        }
        if !word.isEmpty { result.append(word) }; return result
    }
}

public struct RemoteEntry: Decodable, Equatable {
    public let name: String
    public let path: String
    public let directory: Bool
    public let ignored: Bool?

    public var isIgnored: Bool { ignored == true }
}
public struct RemoteTextMatch: Decodable {
    public let path: String
    public let relative: String
    public let line: Int
    public let text: String
    public let column: Int
    public let length: Int
    public let previewColumn: Int
    public let previewLength: Int
}
public struct RemoteReply: Decodable {
    public let matches: [RemoteTextMatch]?
    public let truncated: Bool?
    public let fileStates: [String:String]?
    public let reports: [[String]]?
    public let installTarget: LanguageInstallTarget?
    public let path: String?
    public let entries: [RemoteEntry]?
    public let content: String?
    public let digest: String?
    public let error: String?
    public let tasks: [RunTask]?
    public let tools: [String:String]?
}
public struct SSHRemote {
    public let host: String
    private var configurationFile: String?
    private static let multiplexOptions: [String] = {
        let directory = FileManager.default.urls(for:.cachesDirectory,in:.userDomainMask)[0].appendingPathComponent("Linvell/ssh",isDirectory:true)
        let pattern = directory.appendingPathComponent("%C").path
        guard pattern.utf8.count+38 < 104 else { return [] }
        do {
            try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
            try FileManager.default.setAttributes([.posixPermissions:0o700],ofItemAtPath:directory.path)
            return ["-o","ControlMaster=auto","-o","ControlPersist=120","-o","ControlPath="+pattern]
        } catch { return [] }
    }()
    public init(host: String) throws {
        guard SSHConfig.validAlias(host),!host.contains("*"),!host.contains("?"),!host.contains("!") else { throw GitError.command("Choose a concrete SSH host.") }
        self.host = host
    }
    init(host: String,configurationFile: String) throws {
        try self.init(host:host)
        self.configurationFile = configurationFile
    }
    public static func quote(_ value: String) -> String {
        // Quoted segments reconstruct the same argument in POSIX shells and fish.
        // fish interprets backslashes inside single quotes differently from POSIX.
        var result = "'"
        for character in value.unicodeScalars {
            if character == "'" { result += "'\"'\"'" }
            else if character == "\\" { result += "'\"\\\\\"'" }
            else { result.unicodeScalars.append(character) }
        }
        return result+"'"
    }
    public func transportArguments(command: String) -> [String] {
        (configurationFile.map { ["-F",$0] } ?? [])+["-T","-o","BatchMode=yes","-o","ConnectTimeout=10","-o","ServerAliveInterval=10","-o","ServerAliveCountMax=2"]+Self.multiplexOptions+["--",host,command]
    }
    public func request(_ operation: String,path: String,content: Data? = nil,digest: String? = nil,repositoryRoot: String? = nil,showsHidden: Bool = true) throws -> RemoteReply {
        var request: [String:String] = ["operation":operation,"path":path]
        if let content { request["content"] = content.base64EncodedString() }
        if let digest { request["digest"] = digest }
        if let repositoryRoot { request["repositoryRoot"] = repositoryRoot }
        if !showsHidden { request["showsHidden"] = "false" }
        let result = try ToolCommand.run(URL(fileURLWithPath:"/usr/bin/ssh"),arguments:transportArguments(command:"python3 -c "+Self.quote(Self.agent)),directory:nil,timeout:45,input:try JSONSerialization.data(withJSONObject:request),maximumOutputBytes:32*1024*1024)
        guard result.succeeded else { throw GitError.command(result.timedOut ? "SSH operation timed out." : result.output) }
        guard let line = result.output.components(separatedBy:.newlines).last(where:{ $0.hasPrefix("LINVELL_JSON:") }) else { throw GitError.command("The remote host needs Python 3 to browse and edit files. Open its SSH terminal to check authentication and Python availability.") }
        let reply = try JSONDecoder().decode(RemoteReply.self,from:Data(line.dropFirst("LINVELL_JSON:".count).utf8))
        if let error = reply.error { throw GitError.command(error) }
        if ["create","mkdir","duplicate","settings-write","rename","trash"].contains(operation) { RemoteDirectoryCache.shared.invalidate(host:host) }
        return reply
    }
    public func searchText(_ query: String,directory: String,caseSensitive: Bool = false) throws -> RemoteReply {
        try request("search-text",path:directory,content:Data(query.utf8),digest:caseSensitive ? "exact" : nil)
    }
    public func renameItem(at path: String,to name: String,in directory: String) throws -> String {
        let result = try request("rename",path:path,content:Data(name.utf8),repositoryRoot:directory)
        guard let destination = result.path else { throw GitError.command("The remote rename was not acknowledged.") }
        return destination
    }
    @discardableResult public func trashItem(at path: String,in directory: String) throws -> String {
        let result = try request("trash",path:path,repositoryRoot:directory)
        guard let destination = result.path else { throw GitError.command("The remote Trash move was not acknowledged.") }
        return destination
    }
    public static func gitCommand(_ arguments: [String],directory: String,sequenceEditor: String? = nil) -> String {
        let editor = sequenceEditor.map { "GIT_SEQUENCE_EDITOR="+quote($0)+" " } ?? ""
        let command = (directory == "~" ? "cd && " : "")+"exec env GIT_TERMINAL_PROMPT=0 GIT_OPTIONAL_LOCKS=0 GIT_EDITOR=true "+editor+"git "+GitRepository.arguments(directory:directory == "~" ? "." : directory,arguments:arguments).map(quote).joined(separator:" ")
        return "/bin/sh -c "+quote(command)
    }
    public func git(_ arguments: [String],directory: String,input: Data? = nil,timeout: TimeInterval = 30) throws -> String {
        let result = try gitExecution(arguments,directory:directory,input:input,timeout:timeout)
        let expectedDifference = arguments.first == "diff" && arguments.contains("--no-index") && result.exitCode == 1 && !result.timedOut
        guard result.succeeded || expectedDifference else { throw GitError.command(result.timedOut ? "SSH Git operation timed out." : result.output) }
        return result.output
    }
    func gitExecution(_ arguments: [String],directory: String,input: Data?,timeout: TimeInterval) throws -> ToolResult {
        guard (directory.hasPrefix("/") || directory == "~"),!directory.utf8.contains(0) else { throw GitError.invalidPath }
        return try ToolCommand.run(URL(fileURLWithPath:"/usr/bin/ssh"),arguments:transportArguments(command:Self.gitCommand(arguments,directory:directory)),directory:nil,timeout:timeout+10,input:input,trimOutput:false,maximumOutputBytes:16*1024*1024)
    }
    // Fixed stdlib-only protocol. No server installation, shell interpolation or credentials are sent.
    public static let agent = #"""
import os,sys,json,base64,hashlib,tempfile,stat
def digest(data): return hashlib.sha256(data).hexdigest()

def ignored_entries(path,entries):
    import subprocess
    if not entries: return
    inputs=b''.join(os.fsencode(e['path'])+b'\0' for e in entries)
    try:
        result=subprocess.run(['git','--no-optional-locks','-c','core.fsmonitor=false','-C',path,'check-ignore','-z','--stdin'],input=inputs,stdout=subprocess.PIPE,stderr=subprocess.DEVNULL,timeout=5)
        if result.returncode==0:
            ignored=set(result.stdout.split(b'\0'))
            for entry in entries:
                if os.fsencode(entry['path']) in ignored: entry['ignored']=True
    except (OSError,subprocess.TimeoutExpired): pass

def exclusive_move(source,dest,trash=False):
    # Atomic on Linux and macOS, including directory and symlink entries.
    import ctypes,errno
    libc=ctypes.CDLL(None,use_errno=True)
    if sys.platform=='darwin' and hasattr(libc,'renamex_np'):
        result=libc.renamex_np(os.fsencode(source),os.fsencode(dest),4)
    elif sys.platform.startswith('linux') and hasattr(libc,'renameat2'):
        result=libc.renameat2(-100,os.fsencode(source),-100,os.fsencode(dest),1)
    else: raise ValueError('This SSH host does not support moving items without overwriting.')
    if result!=0:
        code=ctypes.get_errno()
        if code==errno.EXDEV and trash: raise ValueError('Could not move to the Trash on the same filesystem. The original item was kept.')
        raise OSError(code,os.strerror(code))

def workspace_item(path,root):
    root=os.path.realpath(os.path.expanduser(root))
    parent=os.path.realpath(os.path.dirname(path))
    name=os.path.basename(path)
    if not name or path==root or parent!=os.path.dirname(path) or os.path.commonpath((root,parent))!=root:
        raise ValueError('Choose a file or folder inside the remote workspace.')
    target=os.path.join(parent,name)
    parts=os.path.relpath(target,root).split(os.sep)
    if target==root or '.git' in parts: raise ValueError('Choose a file or folder inside the remote workspace.')
    os.lstat(target)
    return target

def new_workspace_item(path,root):
    root=os.path.realpath(os.path.expanduser(root))
    parent=os.path.dirname(path)
    if parent!=root: workspace_item(parent,root)
    if parent!=os.path.realpath(parent) or os.path.basename(path) in ('','.git','.','..'):
        raise ValueError('Choose a file or folder inside the remote workspace.')
    return path

def trash_item(path):
    import datetime,urllib.parse,uuid
    home=os.path.expanduser('~')
    uid=os.getuid()
    def private_folder(folder):
        os.makedirs(folder,mode=0o700,exist_ok=True)
        entry=os.lstat(folder)
        if not stat.S_ISDIR(entry.st_mode) or entry.st_uid!=uid or entry.st_mode&0o077:
            raise ValueError('The remote Trash folder is not private. The original item was kept.')
    mount=os.path.dirname(path)
    source_dev=os.stat(mount).st_dev
    top=mount
    while not os.path.ismount(top):
        above=os.path.dirname(top)
        if above==top or os.stat(above).st_dev!=source_dev: break
        top=above
    if sys.platform=='darwin':
        trash=os.path.join(home,'.Trash') if os.stat(home).st_dev==source_dev else os.path.join(top,'.Trashes',str(uid))
        private_folder(trash)
        for i in range(100):
            name=os.path.basename(path) if not i else str(i)+'-'+os.path.basename(path)
            if len(os.fsencode(name))>255: name=uuid.uuid4().hex
            destination=os.path.join(trash,name)
            try: exclusive_move(path,destination,trash=True); return destination
            except FileExistsError: continue
        raise ValueError('Could not reserve a name in the remote Trash.')
    data=os.environ.get('XDG_DATA_HOME','')
    if not os.path.isabs(data): data=os.path.join(home,'.local','share')
    ancestor=data
    while not os.path.exists(ancestor): ancestor=os.path.dirname(ancestor)
    if os.stat(ancestor).st_dev==source_dev:
        trash=os.path.join(data,'Trash')
        original=path
    else:
        shared=os.path.join(top,'.Trash')
        shared_ok=False
        try:
            mode=os.lstat(shared).st_mode
            shared_ok=stat.S_ISDIR(mode) and bool(mode&stat.S_ISVTX)
        except FileNotFoundError: pass
        trash=os.path.join(shared,str(uid)) if shared_ok else os.path.join(top,'.Trash-'+str(uid))
        original=os.path.relpath(path,top)
    for folder in (trash,os.path.join(trash,'files'),os.path.join(trash,'info')): private_folder(folder)
    # Keep the visible name and extension when possible, with no replacement.
    stem=os.path.basename(path)
    for i in range(100):
        name=stem if not i else str(i)+'-'+stem
        if len(os.fsencode(name+'.trashinfo'))>255: name=uuid.uuid4().hex
        destination=os.path.join(trash,'files',name)
        info=os.path.join(trash,'info',name+'.trashinfo')
        try:
            fd=os.open(info,os.O_CREAT|os.O_EXCL|os.O_WRONLY,0o600)
        except FileExistsError: continue
        try:
            with os.fdopen(fd,'w',encoding='utf-8') as output:
                output.write('[Trash Info]\nPath='+urllib.parse.quote_from_bytes(os.fsencode(original))+'\nDeletionDate='+datetime.datetime.now().strftime('%Y-%m-%dT%H:%M:%S')+'\n')
            exclusive_move(path,destination,trash=True)
            return destination
        except FileExistsError: os.unlink(info)
        except BaseException:
            os.unlink(info)
            raise
    raise ValueError('Could not reserve a name in the remote Trash.')

def project_files(path):
    import subprocess
    try:
        result=subprocess.run(['git','--no-optional-locks','-c','core.fsmonitor=false','-C',path,'ls-files','-z','--cached','--others','--exclude-standard','--','.'],
                              stdout=subprocess.PIPE,stderr=subprocess.DEVNULL,timeout=5)
        if result.returncode==0 and len(result.stdout)<=16*1024*1024:
            for name in dict.fromkeys(result.stdout.split(b'\0')):
                if name: yield os.path.join(path,os.fsdecode(name))
            return
    except (OSError,subprocess.TimeoutExpired): pass
    excluded={'.git','node_modules','dist','build','.build','DerivedData','vendor','__pycache__','.venv'}
    for base,dirs,names in os.walk(path,followlinks=False):
        dirs[:]=sorted(name for name in dirs if name not in excluded and not os.path.islink(os.path.join(base,name)))
        for name in sorted(names):
            if name!='.git': yield os.path.join(base,name)

def search_text(path,query,exact):
    import time
    if not query or len(query)>4096: raise ValueError('Enter between 1 and 4,096 characters to search.')
    matches=[]
    if not exact: query=query.casefold()
    deadline=time.monotonic()+20
    for scanned,full in enumerate(project_files(path)):
        if scanned>=20000 or time.monotonic()>=deadline: return matches,True
        if os.path.realpath(os.path.dirname(full))!=os.path.dirname(full): continue
        try:
            fd=os.open(full,os.O_RDONLY|os.O_NOFOLLOW|os.O_NONBLOCK)
            with os.fdopen(fd,'rb') as source:
                entry=os.fstat(source.fileno())
                if not stat.S_ISREG(entry.st_mode) or entry.st_size>=2000000: continue
                data=source.read(2000000)
            if len(data)>=2000000 or b'\0' in data: continue
            content=data.decode('utf-8-sig')
        except (OSError,UnicodeError): continue
        for i,line in enumerate(content.replace('\r\n','\n').replace('\r','\n').split('\n'),1):
            searchable=line if exact else line.casefold()
            start=searchable.find(query)
            if start<0: continue
            mapping=None
            if len(searchable)!=len(line):
                mapping=[index for index,ch in enumerate(line) for _ in ch.casefold()]
            def units(value): return len(value.encode('utf-16-le'))//2
            while start>=0:
                end=start+len(query)
                a,b=(start,end) if mapping is None else (mapping[start],mapping[end-1]+1)
                preview_start=max(len(line)-len(line.lstrip()) if line[:a].isspace() else 0,a-20)
                preview_start=min(preview_start,a)
                lead='…' if preview_start>0 and line[:preview_start].strip() else ''
                preview=line[preview_start:preview_start+160]
                matches.append(dict(path=full,relative=os.path.relpath(full,path),line=i,text=lead+preview,
                                    column=units(line[:a]),length=units(line[a:b]),
                                    previewColumn=units(lead+line[preview_start:a]),
                                    previewLength=units(line[a:min(b,preview_start+160)])))
                if len(matches)>=2000: return matches,True
                next_start=end
                while mapping is not None and next_start<len(mapping) and mapping[next_start]<b: next_start+=1
                start=searchable.find(query,next_start)
    return matches,False
try:
    req=json.load(sys.stdin)
    path=os.path.abspath(os.path.expanduser(req['path'] or '~'))
    op=req['operation']
    if op=='list':
        path=os.path.realpath(path)
        entries=[]
        with os.scandir(path) as scan:
            for e in scan:
                if len(entries)>=20000: raise ValueError('Directory contains more than 20,000 entries; open a smaller directory.')
                entries.append(dict(name=e.name,path=e.path,directory=e.is_dir()))
        ignored_entries(path,entries)
        reply=dict(path=path,entries=sorted(entries,key=lambda e:(not e['directory'],e['name'].lower())))
    elif op=='search-text':
        path=os.path.realpath(path)
        if not os.path.isdir(path): raise ValueError('Open a remote project folder to search.')
        query=base64.b64decode(req['content'],validate=True).decode('utf-8')
        matches,truncated=search_text(path,query,req.get('digest')=='exact')
        reply=dict(path=path,matches=matches,truncated=truncated)
    elif op=='duplicate':
        import shutil
        source=workspace_item(path,req['repositoryRoot'])
        name=os.path.basename(source)
        mode=os.lstat(source).st_mode
        folder=stat.S_ISDIR(mode)
        if not (folder or stat.S_ISREG(mode) or stat.S_ISLNK(mode)):
            raise ValueError('Only regular files, folders and symbolic links can be duplicated.')
        stem,ext=(name,'') if folder else os.path.splitext(name)
        # Stage next to the source and publish only when the copy is complete.
        parent=os.path.dirname(source)
        with tempfile.TemporaryDirectory(prefix='.linvell-copy-',dir=parent) as staging:
            copy=os.path.join(staging,'item')
            if folder: shutil.copytree(source,copy,symlinks=True)
            else: shutil.copy2(source,copy,follow_symlinks=False)
            for i in range(1,1001):
                destination=os.path.join(parent,stem+(' copy' if i==1 else ' copy '+str(i))+ext)
                try: exclusive_move(copy,destination); break
                except FileExistsError: continue
            else: raise FileExistsError('Could not find an available name for the copy.')
        reply=dict(path=destination)
    elif op=='mkdir':
        path=new_workspace_item(path,req['repositoryRoot'])
        os.mkdir(path)
        reply=dict(path=path)
    elif op in ('rename','trash'):
        path=workspace_item(path,req['repositoryRoot'])
        if op=='rename':
            name=base64.b64decode(req['content'],validate=True).decode('utf-8')
            if not name.strip() or name in ('.','..','.git') or '/' in name or '\0' in name:
                raise ValueError('Enter a single file or folder name.')
            destination=os.path.join(os.path.dirname(path),name)
            if destination!=path: exclusive_move(path,destination)
        else: destination=trash_item(path)
        reply=dict(path=destination)
    elif op=='git-modification':
        import subprocess
        result=subprocess.run(['git','-C',path,'ls-files','-z','--cached','--others','--exclude-standard'],capture_output=True,check=True)
        if len(result.stdout)>16*1024*1024: raise ValueError('Repository file list exceeds preview limits.')
        latest=0
        for relative in result.stdout.split(b'\0'):
            if not relative: continue
            filename=os.path.join(path,os.fsdecode(relative))
            try: modified=os.stat(filename).st_mtime
            except OSError:
                try: modified=os.stat(os.path.dirname(filename)).st_mtime
                except OSError: continue
            latest=max(latest,modified)
        reply=dict(digest=str(latest))
    elif op=='git-state':
        import subprocess
        gitdir=os.fsdecode(subprocess.check_output(['git','-C',path,'rev-parse','--absolute-git-dir'])).rstrip('\n')
        states={}
        for name in ('MERGE_HEAD','MERGE_MSG','CHERRY_PICK_HEAD','REVERT_HEAD','rebase-merge','rebase-apply'):
            target=os.path.join(gitdir,name)
            if not os.path.exists(target): continue
            if os.path.isdir(target):
                states[name]=''
                for item in ('stopped-sha','msgnum','end','head-name'):
                    filename=os.path.join(target,item)
                    if os.path.isfile(filename):
                        with open(filename,'rb') as f: states[name+'/'+item]=f.read(4096).decode(errors='replace')
            elif os.path.isfile(target):
                with open(target,'rb') as f: states[name]=f.read(65536).decode(errors='replace')
        reply=dict(fileStates=states)
    elif op=='git-scan':
        found=[]
        for folder,dirs,files in os.walk(path):
            if '.git' in dirs or '.git' in files:
                found.append([folder])
                if len(found)>=1000: break
            depth=0 if folder==path else len(os.path.relpath(folder,path).split(os.sep))
            dirs[:]=[d for d in dirs if not d.startswith('.') and d not in ('node_modules','build','target','vendor')] if depth<3 else []
        reply=dict(reports=found)
    elif op=='git-exists':
        reply=dict(digest='1' if os.path.lexists(path) else '0')
    elif op=='git-activity':
        import subprocess
        values=[]
        for name in ('HEAD','index','logs/HEAD'):
            result=subprocess.run(['git','-C',path,'rev-parse','--path-format=absolute','--git-path',name],capture_output=True,check=True)
            filename=os.fsdecode(result.stdout).rstrip('\n')
            try: values.append(os.stat(filename).st_mtime)
            except FileNotFoundError: pass
        reply=dict(digest=str(max(values,default=0)))
    elif op=='filter-files':
        query=base64.b64decode(req['content'],validate=True).decode('utf-8').casefold()
        entries=[]
        shows_hidden=req.get('showsHidden')!='false'
        for base,dirs,names in os.walk(path,followlinks=False):
            if not shows_hidden:
                dirs[:]=[name for name in dirs if not name.startswith('.')]
                names=[name for name in names if not name.startswith('.')]
            for name in dirs+names:
                full=os.path.join(base,name)
                relative=os.path.relpath(full,path)
                if query in relative.casefold():
                    entries.append(dict(name=relative,path=full,directory=os.path.isdir(full)))
                    if len(entries)>=500: break
            if len(entries)>=500: break
        ignored_entries(path,entries)
        reply=dict(path=path,entries=entries)
    elif op=='quick-files':
        path=os.path.realpath(path)
        entries=[]
        for full in project_files(path):
            if os.path.realpath(os.path.dirname(full))!=os.path.dirname(full): continue
            try: entry=os.lstat(full)
            except OSError: continue
            if not stat.S_ISREG(entry.st_mode): continue
            entries.append(dict(name=os.path.relpath(full,path),path=full,directory=False))
            if len(entries)>=20000: break
        reply=dict(path=path,entries=entries)
    elif op=='files':
        entries=[]
        excluded={'.git','node_modules','dist','build','.build','DerivedData','vendor','__pycache__','.venv'}
        for base,dirs,files in os.walk(path,followlinks=False):
            dirs[:]=[name for name in dirs if name not in excluded and not os.path.islink(os.path.join(base,name))]
            for name in files:
                full=os.path.join(base,name)
                if not os.path.islink(full): entries.append(dict(name=os.path.relpath(full,path),path=full,directory=False))
                if len(entries)>=20000: break
            if len(entries)>=20000: break
        reply=dict(path=path,entries=entries)
    elif op in ('settings-read','settings-write'):
        base=os.path.realpath(path)
        folder=os.path.join(base,'.linvell')
        config=os.path.join(folder,'settings.json')
        if not os.path.isdir(base): raise ValueError('Open a project folder before saving project settings.')
        if os.path.islink(folder) or os.path.islink(config): raise ValueError('Project settings cannot use a symlink.')
        def readsettings():
            if not os.path.exists(config): return b'{}\n','missing'
            if os.path.getsize(config)>1024*1024: raise ValueError('Project settings exceed 1 MiB.')
            with open(config,'rb') as source: value=source.read(1024*1024+1)
            return value,digest(value)
        if op=='settings-write':
            import fcntl
            value=base64.b64decode(req['content'],validate=True)
            if len(value)>1024*1024: raise ValueError('Project settings exceed 1 MiB.')
            os.makedirs(folder,mode=0o700,exist_ok=True)
            lockfd=os.open(os.path.join(folder,'.settings.lock'),os.O_CREAT|os.O_RDWR|os.O_NOFOLLOW,0o600)
            with os.fdopen(lockfd,'wb') as lock:
                fcntl.flock(lock.fileno(),fcntl.LOCK_EX)
                previous,expected=readsettings()
                if expected!=req.get('digest'): raise ValueError('Project settings changed. Reload them before saving.')
                fd,temporary=tempfile.mkstemp(dir=folder,prefix='.settings-')
                try:
                    with os.fdopen(fd,'wb') as target: target.write(value);target.flush();os.fsync(target.fileno())
                    os.replace(temporary,config)
                finally:
                    if os.path.exists(temporary): os.unlink(temporary)
        value,checksum=readsettings()
        reply=dict(path=config,content=base64.b64encode(value).decode(),digest=checksum)
    elif op=='editor-file-states':
        paths=json.loads(base64.b64decode(req.get('content','W10=')))
        if not isinstance(paths,list) or len(paths)>5000:raise ValueError('Too many open files or expanded directories to watch.')
        states={}
        for name in paths:
            name=os.path.abspath(os.path.expanduser(name))
            try:
                item=os.stat(name)
                states[name]=str(item.st_mtime_ns)+':'+str(item.st_size)+':'+str(item.st_ino)
            except FileNotFoundError:states[name]='missing'
        reply=dict(path=path,fileStates=states)
    elif op=='language-file-states':
        states={};truncated=False
        excluded={'.git','node_modules','.venv','venv','__pycache__','build','dist','.build'}
        extensions={'swift','py','pyi','js','jsx','mjs','cjs','ts','tsx','c','h','cpp','hpp','cc','m','mm','go','rs','java','kt','cs','rb','php','sh','lua','r','dart','html','css','scss','json','toml','yaml','yml','v','sv','vhd','vhdl','csproj','fsproj','vbproj','sln','slnx','props','targets'}
        for directory,dirs,names in os.walk(path,followlinks=False):
            dirs[:]=[name for name in dirs if name not in excluded and not os.path.islink(os.path.join(directory,name)) and not (name=='tools' and os.path.basename(directory)=='.linvell')]
            for name in names:
                if name.rsplit('.',1)[-1].lower() not in extensions and name not in {'go.mod','go.sum','Cargo.lock','Package.resolved','Makefile','CMakeLists.txt','compile_flags.txt','requirements.txt','Gemfile','Gemfile.lock','composer.lock','yarn.lock'}:continue
                filename=os.path.join(directory,name)
                try:
                    item=os.lstat(filename)
                    if stat.S_ISREG(item.st_mode):states[filename]=str(item.st_mtime_ns)+':'+str(item.st_size)
                except OSError:continue
                if len(states)>=20000:truncated=True;break
            if truncated:break
        if truncated:raise ValueError('Remote source watch exceeds 20,000 files; narrow the project folder.')
        fingerprint=hashlib.sha256(json.dumps(states,sort_keys=True,separators=(',',':')).encode()).hexdigest()
        reply=dict(path=path,digest=fingerprint)
        if fingerprint!=req.get('digest'):reply['fileStates']=states
    elif op=='project-tools':
        import subprocess,platform,shutil
        section=int(base64.b64decode(req.get('content','MA==')))
        def command(args):
            try:
                with tempfile.TemporaryFile() as output:
                    result=subprocess.run(args,cwd=path,stdout=output,stderr=subprocess.STDOUT,timeout=5,env=dict(os.environ,GIT_TERMINAL_PROMPT='0',GIT_OPTIONAL_LOCKS='0',DOTNET_CLI_TELEMETRY_OPTOUT='1'))
                    output.seek(0);return output.read(128*1024).decode('utf-8',errors='replace').strip()
            except Exception as error:return str(error)
        def git(args):return command(['git','--no-optional-locks','-c','core.fsmonitor=false']+args)
        reports=[]
        if section==0:
            versions=[]
            for label,tool in [('Node','node'),('npm','npm'),('Python','python3'),('Swift','swift'),('.NET','dotnet')]:
                versions.append(label+'\n'+(command([tool,'--version']) if shutil.which(tool) else 'Not installed'))
            reports=[['Installed runtimes','\n\n'.join(versions)],['Git status',git(['status','--short','--branch'])]]
        elif section==1:
            for name in ['package.json','requirements.txt','.nvmrc','.node-version','.python-version','.tool-versions','global.json','pyproject.toml','Package.swift','Cargo.toml','go.mod']:
                filename=os.path.join(path,name)
                if os.path.isfile(filename):
                    with open(filename,'rb') as source:reports.append([name,source.read(128*1024).decode('utf-8',errors='replace')])
            if not reports:reports=[['Project manifests','No supported manifest was found at this project root.']]
        elif section==2:
            reports=[['Recent commits',git(['log','-n','15','--date=short','--format=%h  %ad  %s'])],['Collaborators',git(['shortlog','-sn','HEAD'])]]
        else:
            usage=shutil.disk_usage(path)
            reports=[['System',platform.platform()+'\n'+str(os.cpu_count())+' logical cores'],['Project volume','Available: '+str(usage.free)+' bytes\nCapacity: '+str(usage.total)+' bytes']]
        reply=dict(path=os.path.realpath(path),reports=reports)
    elif op=='language-tool-probe':
        import platform,shutil,subprocess
        node=shutil.which('node') or ''
        version=''
        if node:
            probe=subprocess.run([node,'--version'],capture_output=True,timeout=10)
            if probe.returncode==0:version=probe.stdout.decode().strip()
        reply=dict(path=os.path.realpath(path),installTarget=dict(platform=sys.platform,architecture=platform.machine().lower(),libc=platform.libc_ver()[0],node=node,nodeVersion=version))
    elif op=='toolchains':
        import shutil
        names=['swift','sourcekit-lsp','python3','python','pyright-langserver','basedpyright-langserver','pylsp','node','typescript-language-server','clang','gcc','clangd','go','gopls','rustc','rust-analyzer','java','jdtls','dotnet','csharp-ls','ruby','ruby-lsp','php','phpactor','bash','zsh','bash-language-server','lua','luajit','lua-language-server','R','vscode-html-language-server','vscode-css-language-server','vscode-json-language-server','clang++','g++','iverilog','verilator','verible-verilog-ls','ghdl','vhdl_ls','dart']
        tools={name:shutil.which(name) for name in names if shutil.which(name)}
        for relative in ['.venv/bin/python','venv/bin/python']:
            candidate=os.path.join(path,relative)
            if os.path.isfile(candidate) and os.access(candidate,os.X_OK): tools[relative]=candidate
        if 'swift' in tools and 'sourcekit-lsp' not in tools:
            candidate=os.path.join(os.path.dirname(tools['swift']),'sourcekit-lsp')
            if os.path.isfile(candidate) and os.access(candidate,os.X_OK): tools['sourcekit-lsp']=candidate
        tools['__home']=os.path.expanduser('~')
        tools['__root']=os.path.realpath(path)
        reply=dict(path=path,tools=tools)
    elif op=='tasks':
        tasks=[]
        manifest=os.path.join(path,'package.json')
        if os.path.isfile(manifest):
            with open(manifest) as f: scripts=json.load(f).get('scripts',{})
            import shlex
            tasks += [dict(label='npm: '+k,command='npm run '+shlex.quote(k)) for k in sorted(scripts)]
        if os.path.isfile(os.path.join(path,'Package.swift')): tasks += [dict(label='Swift: run',command='swift run'),dict(label='Swift: test',command='swift test')]
        if os.path.isfile(os.path.join(path,'Makefile')): tasks.append(dict(label='Make',command='make'))
        tools={}
        for folder in ('.venv','venv','.conda','env',''):
            prefix=os.path.join(path,folder)
            if not any(os.path.exists(os.path.join(prefix,key)) for key in ('pyvenv.cfg','conda-meta')): continue
            for name in ('python','python3'):
                executable=os.path.join(prefix,'bin',name)
                if os.path.isfile(executable) and os.access(executable,os.X_OK):
                    tools['projectPython']=executable
                    break
            if tools: break
        reply=dict(path=path,tasks=tasks,tools=tools)
    elif op=='create':
        if req.get('repositoryRoot'): path=new_workspace_item(path,req['repositoryRoot'])
        data=base64.b64decode(req.get('content',''),validate=True)
        if len(data)>16*1024*1024: raise ValueError('Remote file exceeds 16 MiB.')
        with open(path,'xb') as f: f.write(data)
        reply=dict(path=path,digest=digest(data))
    elif op=='review-blob':
        import subprocess,re
        spec=req.get('digest','')
        if not re.fullmatch(r'(?:(?:[0-9a-f]{40}|[0-9a-f]{64})?:.+|[0-9a-f]{40}|[0-9a-f]{64})',spec): raise ValueError('Invalid Git object.')
        size=subprocess.run(['git','--no-pager','-C',path,'cat-file','-s',spec],stdout=subprocess.PIPE,stderr=subprocess.PIPE)
        if size.returncode or int(size.stdout)>16*1024*1024: raise ValueError('File unavailable or too large for a preview.')
        run=subprocess.run(['git','--no-pager','-C',path,'cat-file','blob',spec],stdout=subprocess.PIPE,stderr=subprocess.PIPE)
        if run.returncode: raise ValueError('This file does not exist in the selected revision.')
        if len(run.stdout)>16*1024*1024: raise ValueError('File too large for a preview.')
        reply=dict(path=path,content=base64.b64encode(run.stdout).decode())
    elif op=='review-read':
        root=os.path.realpath(req['repositoryRoot'])
        relative=os.path.relpath(path,req['repositoryRoot'])
        parts=[part for part in relative.split('/') if part and part!='.']
        if not parts or '..' in parts: raise ValueError('The Git path is invalid.')
        limit=16*1024*1024 if req.get('digest') in ('large','diff') else 1024*1024
        parent=os.open(root,os.O_RDONLY|os.O_DIRECTORY|os.O_NOFOLLOW)
        fd=None
        try:
            for part in parts[:-1]:
                nextfd=os.open(part,os.O_RDONLY|os.O_DIRECTORY|os.O_NOFOLLOW|os.O_NONBLOCK,dir_fd=parent)
                os.close(parent); parent=nextfd
            if req.get('digest')=='diff' and stat.S_ISLNK(os.stat(parts[-1],dir_fd=parent,follow_symlinks=False).st_mode):
                reply=dict(path=path,content='')
                print('LINVELL_JSON:'+json.dumps(reply)); sys.exit(0)
            fd=os.open(parts[-1],os.O_RDONLY|os.O_NOFOLLOW|os.O_NONBLOCK,dir_fd=parent)
            before=os.fstat(fd)
            if not stat.S_ISREG(before.st_mode): raise ValueError('The Git path is invalid.')
            if before.st_size>limit: raise ValueError('File too large for a preview.')
            chunks=[]; count=0
            while count<=limit:
                chunk=os.read(fd,min(65536,limit+1-count))
                if not chunk: break
                chunks.append(chunk); count+=len(chunk)
            if count>limit: raise ValueError('File too large for a preview.')
            after=os.fstat(fd)
            current=os.stat(parts[-1],dir_fd=parent,follow_symlinks=False)
            def identity(value): return (value.st_dev,value.st_ino,value.st_size,value.st_mode,value.st_mtime_ns,value.st_ctime_ns)
            if identity(before)!=identity(after) or identity(after)!=identity(current): raise ValueError('The file changed while loading. Refresh and try again.')
            data=b''.join(chunks)
        finally:
            if fd is not None: os.close(fd)
            os.close(parent)
        reply=dict(path=path,content=base64.b64encode(data).decode(),digest=digest(data))
    elif op=='read':
        path=os.path.realpath(path)
        if os.path.getsize(path)>16*1024*1024: raise ValueError('Remote editor limit: 16 MiB per file.')
        with open(path,'rb') as f: data=f.read(16*1024*1024+1)
        if len(data)>16*1024*1024: raise ValueError('Remote file exceeds 16 MiB.')
        reply=dict(path=path,content=base64.b64encode(data).decode(),digest=digest(data))
    elif op=='write':
        if req.get('repositoryRoot'):
            path=workspace_item(path,req['repositoryRoot'])
            if not stat.S_ISREG(os.lstat(path).st_mode): raise ValueError('Expected a regular working tree file.')
        path=os.path.realpath(path)
        with open(path,'rb') as f: previous=f.read(16*1024*1024+1)
        if digest(previous)!=req['digest']: raise ValueError('The remote file changed. Save a local copy and reopen before replacing remote content.')
        data=base64.b64decode(req['content'],validate=True)
        if len(data)>16*1024*1024: raise ValueError('Remote file exceeds 16 MiB.')
        mode=stat.S_IMODE(os.stat(path).st_mode)
        fd,tmp=tempfile.mkstemp(prefix='.linvell-',dir=os.path.dirname(path))
        try:
            with os.fdopen(fd,'wb') as f:
                f.write(data); f.flush(); os.fsync(f.fileno())
            os.chmod(tmp,mode)
            with open(path,'rb') as f: current=f.read(16*1024*1024+1)
            if digest(current)!=req['digest']: raise ValueError('The remote file changed during save.')
            os.replace(tmp,path)
        finally:
            if os.path.exists(tmp): os.unlink(tmp)
        reply=dict(path=path,digest=digest(data))
    else: raise ValueError('Unsupported operation')
except Exception as e: reply=dict(error=str(e))
print('LINVELL_JSON:'+json.dumps(reply))
"""#
}
