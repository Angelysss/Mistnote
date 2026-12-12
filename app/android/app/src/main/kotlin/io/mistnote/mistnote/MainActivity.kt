package io.mistnote.mistnote

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.provider.DocumentsContract as Documents
import android.provider.DocumentsContract.Document as Doc
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.InputStream
import java.io.IOException
import java.security.MessageDigest
import java.util.concurrent.Executors

internal fun validName(name: String): String {
    require(name.isNotBlank() && name != "." && name != ".." &&
        name.none { it == '/' || it == '\\' || it == '\u0000' || it == ':' }) { "文件名无效" }
    return name
}
internal fun pieces(path: String): List<String> =
    if (path.isEmpty()) emptyList() else path.split('/').map(::validName)
internal fun InputStream.complete(): ByteArray {
    val out = ByteArrayOutputStream()
    val buf = ByteArray(65536)
    while (true) {
        val n = read(buf)
        if (n < 0) break
        if (out.size() + n > 32*1024*1024) throw IOException("文件过大，未打开")
        out.write(buf, 0, n)
    }
    return out.toByteArray()
}
internal fun checkVersion(bytes: ByteArray, expected: ByteArray?) {
    if (expected == null || !MessageDigest.isEqual(MessageDigest.getInstance("SHA-256").digest(bytes), expected))
        throw Changed()
}
internal class Changed : IOException("原文件已更改，请另存副本")
internal data class Entry(val name:String, val folder:Boolean, val uri:Uri?=null, val size:Long?=null)
internal interface Store {
    fun list(path:String):List<Entry>
    fun read(path:String):ByteArray
    fun create(path:String,folder:Boolean,bytes:ByteArray)
    fun save(path:String,expected:ByteArray,bytes:ByteArray)
    fun move(path:String,destination:String,expected:ByteArray)
    fun delete(path:String,expected:ByteArray)
    fun renameFolder(path:String, destination:String)
    fun deleteFolder(path:String)
}

internal class StorageWorkers : AutoCloseable {
    // Preserve write ordering on each backend. A stalled network operation
    // or closing a session must never block the document picker or local I/O.
    private val localIo = Executors.newSingleThreadExecutor()
    private val smbIo = Executors.newSingleThreadExecutor()
    fun execute(local: Boolean, work: Runnable) {
        (if (local) localIo else smbIo).execute(work)
    }

    override fun close() {
        localIo.shutdown()
        smbIo.shutdown()
    }
}

class MainActivity : FlutterActivity() {
    private val workers = StorageWorkers()
    private var local: Local? = null
    private var picking: MethodChannel.Result? = null
    private var remote: NasStore? = null
    private val grants = Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION

    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        MethodChannel(engine.dartExecutor.binaryMessenger,"mistnote/files").setMethodCallHandler { call, result ->
            if (call.method == "pick") {
                if(picking!=null) { result.error("busy","请先选完目录",null); return@setMethodCallHandler }
                picking=result
                val intent=Intent(Intent.ACTION_OPEN_DOCUMENT_TREE)
                    .addFlags(grants or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION or Intent.FLAG_GRANT_PREFIX_URI_PERMISSION)
                try { startActivityForResult(intent,172) }
                catch(e:Exception) { picking=null;result.error("picker","系统无法选择目录",null) }
            } else if (call.method == "disconnect") {
                val info = call.argument<Map<String, String>>("vault")!!
                workers.execute(local = false) {
                    val cached = remote
                    if (cached != null && cached.config.filterKeys { it != "password" } == info) {
                        remote = null
                        cached.dispose()
                    }
                }
                result.success(null)
            } else {
                val isLocal = call.argument<Map<String, String>>("vault")?.containsKey("tree") == true
                workers.execute(isLocal) {
                    try {
                        val answer=operate(call)
                        runOnUiThread { result.success(answer) }
                    } catch (e:Exception) {
                        val conflict=e is Changed
                        val msg=when(e) {
                            is Changed, is IllegalArgumentException, is IllegalStateException -> e.message
                            is SecurityException -> "无权限，请重新授权目录"
                            else -> if(e.message?.contains("STATUS_OBJECT_NAME_COLLISION")==true) "同名文件已存在"
                                else if(e.message?.contains("STATUS_LOGON_FAILURE")==true) "登录失败，请检查账号与密码"
                                else if(e.message?.contains("STATUS_ACCESS_DENIED")==true) "服务器拒绝访问，请检查权限"
                                else if(e is IOException && e.message?.firstOrNull()?.code ?: 0 > 127) e.message
                                else "文件操作失败，请检查路径、连接和权限"
                        }
                        if (!isLocal && call.method != "shares") {
                            remote?.dispose()
                            remote=null
                        }
                        runOnUiThread { result.error(if(conflict)"changed" else "io",msg,null) }
                    }
                }
            }
        }
    }

    @Deprecated("Flutter activity result bridge")
    override fun onActivityResult(requestCode:Int,resultCode:Int,data:Intent?) {
        super.onActivityResult(requestCode,resultCode,data)
        if(requestCode!=172)return
        val pending=picking ?: return
        picking=null
        val tree=data?.data
        if(resultCode!=Activity.RESULT_OK || tree==null) { pending.success(null);return }
        try {
            contentResolver.takePersistableUriPermission(tree, data.flags and grants)
            workers.execute(local = true) {
                val title=runCatching { Local(tree).title() }.getOrNull() ?: "本地目录"
                runOnUiThread { pending.success(mapOf("tree" to tree.toString(),"name" to title)) }
            }
        } catch(e:Exception){ pending.error("grant","未获得目录访问权限",null) }
    }

    private fun operate(call:MethodCall):Any? {
        val config=call.argument<Map<String,String>>("vault")!!
        if (call.method == "shares") return NasStore.shares(config)
        val store:Store = if(config.containsKey("tree")) {
            val tree = Uri.parse(config.getValue("tree"))
            if (call.method == "release") {
                if (local?.tree == tree) local = null
                val grant = contentResolver.persistedUriPermissions.firstOrNull { it.uri == tree }
                if (grant != null) {
                    val read = if (grant.isReadPermission) Intent.FLAG_GRANT_READ_URI_PERMISSION else 0
                    val write = if (grant.isWritePermission) Intent.FLAG_GRANT_WRITE_URI_PERMISSION else 0
                    contentResolver.releasePersistableUriPermission(tree, read or write)
                }
                return null
            }
            local?.takeIf { it.tree == tree } ?: Local(tree).also { local = it }
        } else {
            val cached=remote
            if(cached!=null && cached.config==config && cached.connected) cached
            else {
                cached?.dispose()
                NasStore(config).also { remote=it }
            }
        }
        val path=call.argument<String>("path")!!
        if(call.method=="list")return store.list(path).map { mapOf("name" to it.name,"folder" to it.folder) }
        require(pieces(path).isNotEmpty())
        val data=call.argument<ByteArray>("bytes") ?: ByteArray(0)
        val expected=call.argument<ByteArray>("expected")
        when(call.method){
            "read"->return store.read(path)
            "mkdir","create"->store.create(path,call.method=="mkdir",data)
            "save"->store.save(path,expected!!,data)
            "move"->store.move(path,call.argument<String>("destination")!!,expected!!)
            "delete"->store.delete(path,expected!!)
            "renameFolder"->store.renameFolder(path,call.argument<String>("destination")!!)
            "deleteFolder"->store.deleteFolder(path)
            else->error("未知操作")
        }
        return null
    }

    override fun onDestroy(){
        workers.execute(local = false) { remote?.dispose() }
        workers.close()
        super.onDestroy()
    }

    private inner class Local(val tree:Uri):Store {
        val root:Uri=Documents.buildDocumentUriUsingTree(tree,Documents.getTreeDocumentId(tree))
        // Reuse document IDs returned by the parent listing. Never trust
        // those hints for reads, writes, rename or deletion.
        private val folderUris = mutableMapOf<String, Uri>()
        val cr get()=contentResolver
        fun title():String?=cr.query(root,arrayOf(Doc.COLUMN_DISPLAY_NAME),null,null,null)?.use {
            if(it.moveToFirst()) it.getString(0) else null
        }
        private fun children(parent:Uri):List<Entry> {
            val dir=Documents.buildChildDocumentsUriUsingTree(tree,Documents.getDocumentId(parent))
            val columns=arrayOf(Doc.COLUMN_DOCUMENT_ID,Doc.COLUMN_DISPLAY_NAME,Doc.COLUMN_MIME_TYPE,Doc.COLUMN_SIZE)
            val entries=mutableListOf<Entry>()
            val cursor=cr.query(dir,columns,null,null,null) ?: throw IOException("无法读取目录")
            cursor.use {
                while(it.moveToNext()){
                    val uri=Documents.buildDocumentUriUsingTree(tree,it.getString(0))
                    entries.add(Entry(it.getString(1) ?: continue,it.getString(2)==Doc.MIME_TYPE_DIR,uri,
                        if(it.isNull(3))null else it.getLong(3)))
                }
            }
            return entries
        }
        private fun find(path:String):Entry=pieces(path).fold(Entry("",true,root)){ p,n->
            children(p.uri!!).singleOrNull{it.name==n} ?: throw IOException("文件不存在或名称重复")
        }
        private fun destination(path:String):Pair<Uri,String> {
            val parent=find(path.substringBeforeLast('/',"")).uri!!
            val name=validName(path.substringAfterLast('/'))
            check(children(parent).none{it.name.equals(name,true)}){"同名文件已存在"}
            return parent to name
        }
        override fun list(path: String): List<Entry> {
            val cached = folderUris[path]
            val entries = if (cached == null) children(find(path).uri!!) else try {
                children(cached)
            } catch (_: IOException) {
                folderUris.remove(path)
                children(find(path).uri!!)
            }
            val prefix = if (path.isEmpty()) "" else "$path/"
            val folders = entries.filter { it.folder }.associate { prefix + it.name to it.uri!! }
            val stale = folderUris.keys.filterTo(mutableSetOf()) {
                it.substringBeforeLast('/', "") == path && folderUris[it] != folders[it]
            }
            if (stale.isNotEmpty()) folderUris.keys.removeAll { child ->
                child.startsWith(prefix) && (prefix + child.substring(prefix.length).substringBefore('/')) in stale
            }
            folderUris.putAll(folders)
            return entries
        }
        private fun load(entry:Entry):ByteArray {
            val bytes=cr.openInputStream(entry.uri!!)?.use{it.complete()} ?: throw IOException("无法读取文件")
            if(entry.size!=null && entry.size>0 && entry.size!=bytes.size.toLong()) throw IOException("文件未完整读取")
            return bytes
        }
        override fun read(path:String)=load(find(path))
        private fun write(uri:Uri,bytes:ByteArray) {
            val stream=cr.openOutputStream(uri,"wt") ?: throw IOException("无法写入文件")
            stream.use{it.write(bytes)}
        }
        override fun create(path:String,folder:Boolean,bytes:ByteArray) {
            val (parent,name)=destination(path)
            val uri=Documents.createDocument(cr,parent,if(folder)Doc.MIME_TYPE_DIR else "text/markdown",name)
                ?: throw IOException("创建失败")
            try {
                check(children(parent).any{it.name==name && it.uri==uri}){"系统更改了名称，请换一个名称"}
                if(!folder && bytes.isNotEmpty()) write(uri,bytes)
            }catch(e:Exception){ runCatching{Documents.deleteDocument(cr,uri)};throw e }
        }
        override fun save(path:String,expected:ByteArray,bytes:ByteArray) {
            val file=find(path)
            val before=load(file)
            checkVersion(before,expected)
            try {
                write(file.uri!!,bytes)
                check(read(path).contentEquals(bytes)){"写入校验失败"}
            }catch(e:Exception){
                runCatching { write(file.uri!!,before) }
                throw e
            }
        }
        override fun move(path:String,destination:String,expected:ByteArray){
            val (parent,name)=destination(destination)
            val entry=find(path)
            checkVersion(load(entry),expected)
            val old=find(path.substringBeforeLast('/',"")).uri!!
            if(parent==old) {
                checkNotNull(Documents.renameDocument(cr,entry.uri!!,name)){"重命名失败"}
            }else{
                require(entry.name==name)
                checkNotNull(Documents.moveDocument(cr,entry.uri!!,old,parent)){"此目录不支持移动"}
            }
        }
        override fun delete(path:String,expected:ByteArray) {
            val entry=find(path)
            checkVersion(load(entry),expected)
            check(Documents.deleteDocument(cr,entry.uri!!)){"删除失败"}
        }
        private fun folder(path: String): Uri {
            require(pieces(path).isNotEmpty()) { "不能操作文档库根目录" }
            val entry = find(path)
            check(entry.folder && entry.uri != root) { "文件夹已变化，请刷新" }
            return checkNotNull(entry.uri)
        }
        override fun renameFolder(path: String, destination: String) {
            require(pieces(path).dropLast(1) == pieces(destination).dropLast(1))
            val (_, name) = destination(destination)
            checkNotNull(Documents.renameDocument(cr, folder(path), name)) { "文件夹重命名失败" }
        }
        override fun deleteFolder(path: String) {
            check(Documents.deleteDocument(cr, folder(path))) { "文件夹删除失败" }
        }
    }
}
