package io.mistnote.mistnote

import com.hierynomus.msdtyp.AccessMask
import com.hierynomus.msfscc.FileAttributes
import com.hierynomus.mssmb2.SMB2CreateDisposition
import com.hierynomus.mssmb2.SMB2CreateOptions
import com.hierynomus.mssmb2.SMB2ShareAccess
import com.hierynomus.security.bc.BCSecurityProvider
import com.hierynomus.smbj.SMBClient
import com.hierynomus.smbj.SmbConfig
import com.hierynomus.smbj.auth.AuthenticationContext
import com.hierynomus.smbj.session.Session
import com.hierynomus.smbj.share.DiskShare
import com.hierynomus.smbj.share.File
import com.rapid7.client.dcerpc.mssrvs.ServerService
import com.rapid7.client.dcerpc.transport.SMBTransportFactories
import java.io.IOException
import java.util.UUID
import java.util.concurrent.TimeUnit

/** All calls (including connection teardown) run on the file channel's serial worker. */
internal class NasStore(val config:Map<String,String>):Store {
    companion object {
        private fun newClient() = SMBClient(SmbConfig.builder()
            .withSecurityProvider(BCSecurityProvider())
            .withSigningEnabled(true)
            .withTimeout(15,TimeUnit.SECONDS)
            .withSoTimeout(20,TimeUnit.SECONDS)
            .build())

        private fun login(client: SMBClient, config: Map<String, String>): Session {
            val connection = client.connect(config.getValue("host"), config.getValue("port").toInt())
            val user = config.getValue("user")
            // Samba guest shares expect a guest login, not an SMB null session.
            val credentials = if (user.isEmpty()) AuthenticationContext.guest()
                else AuthenticationContext(user, config.getValue("password").toCharArray(), config.getValue("domain"))
            return connection.authenticate(credentials)
        }

        // Ask this server for its published disk shares. Do not mount each
        // share, or interrupt the workspace's current connection, to list names.
        @JvmStatic
        fun shares(config: Map<String, String>): List<String> = newClient().use { client ->
            val session = login(client, config)
            val transport = SMBTransportFactories.SRVSVC.getTransport(session)
            ServerService(transport).getShares1()
                .filter { (it.type and 0xffff) == 0 && (it.type and Int.MIN_VALUE) == 0 }
                .map { it.netName }
                .filter { !it.endsWith('$') && runCatching { validName(it) }.isSuccess }
                .distinctBy { it.lowercase() }
                .sortedWith(String.CASE_INSENSITIVE_ORDER)
        }
    }

    private val root=pieces(config.getValue("root"))
    private val client=newClient()
    private val disk:DiskShare
    init {
        try {
            val session=login(client, config)
            disk=session.connectShare(validName(config.getValue("share"))) as DiskShare
        }catch(e:Exception){ dispose();throw e }
    }
    val connected get()=disk.isConnected
    fun dispose(){runCatching {client.close()} }
    private fun key(path:String)=(root+pieces(path)).joinToString("\\")
    override fun list(path:String)=disk.list(key(path))
        .filter{it.fileName!="." && it.fileName!=".."}
        .map {Entry(it.fileName,(it.fileAttributes and 16L)!=0L)}
    private fun reader(path:String,mutate:Boolean=false):File {
        val permissions=mutableSetOf(AccessMask.GENERIC_READ)
        if(mutate)permissions.add(AccessMask.DELETE)
        return disk.openFile(key(path),permissions,setOf(FileAttributes.FILE_ATTRIBUTE_NORMAL),
            setOf(SMB2ShareAccess.FILE_SHARE_READ,SMB2ShareAccess.FILE_SHARE_DELETE),
            SMB2CreateDisposition.FILE_OPEN, setOf(SMB2CreateOptions.FILE_NON_DIRECTORY_FILE))
    }
    private fun load(file:File):ByteArray {
        val size=file.fileInformation.standardInformation.endOfFile
        val bytes=file.inputStream.use{it.complete()}
        if(size!=bytes.size.toLong())throw IOException("传输中断，未读取完整文件")
        return bytes
    }
    override fun read(path:String)=reader(path).use{load(it)}

    private fun newFile(path:String)=disk.openFile(key(path),
        setOf(AccessMask.GENERIC_WRITE,AccessMask.GENERIC_READ,AccessMask.DELETE),
        setOf(FileAttributes.FILE_ATTRIBUTE_NORMAL),setOf(SMB2ShareAccess.FILE_SHARE_READ),
        SMB2CreateDisposition.FILE_CREATE,setOf(SMB2CreateOptions.FILE_NON_DIRECTORY_FILE))
    private fun write(file:File,bytes:ByteArray){
        if(bytes.isNotEmpty())file.outputStream.use{it.write(bytes)}
        file.flush()
        check(load(file).contentEquals(bytes)){"写入校验失败"}
    }

    override fun create(path:String,folder:Boolean,bytes:ByteArray){
        if(folder){ disk.mkdir(key(path));return }
        newFile(path).use { file->
            try { write(file,bytes) }
            catch(e:Exception){runCatching{file.deleteOnClose()};throw e}
        }
    }

    override fun save(path:String,expected:ByteArray,bytes:ByteArray){
        // Only a verified sibling file can replace the original. Never truncate
        // the original across a network connection.
        val temp=path.substringBeforeLast('/',"").let{if(it.isEmpty())"" else "$it/"}+
            ".mist-"+UUID.randomUUID().toString()+".tmp"
        val pending=newFile(temp)
        try {
            pending.use { next->
                write(next,bytes)
                reader(path).use { checkVersion(load(it),expected) }
                next.rename(key(path),true)
            }
        }catch(e:Exception){
            runCatching { disk.rm(key(temp)) }
            throw e
        }
    }

    override fun move(path:String,destination:String,expected:ByteArray) {
        require(pieces(destination).isNotEmpty())
        reader(path,true).use {
            checkVersion(load(it),expected)
            it.rename(key(destination),false)
        }
    }
    override fun delete(path:String,expected:ByteArray) {
        reader(path,true).use {
            checkVersion(load(it),expected)
            it.deleteOnClose()
        }
    }

    override fun renameFolder(path: String, destination: String) {
        require(pieces(path).isNotEmpty() && pieces(destination).isNotEmpty())
        require(pieces(path).dropLast(1) == pieces(destination).dropLast(1))
        disk.openDirectory(key(path), setOf(AccessMask.DELETE, AccessMask.GENERIC_READ),
            setOf(FileAttributes.FILE_ATTRIBUTE_DIRECTORY), SMB2ShareAccess.ALL,
            SMB2CreateDisposition.FILE_OPEN, setOf(SMB2CreateOptions.FILE_DIRECTORY_FILE)).use {
            it.rename(key(destination), false)
        }
    }

    override fun deleteFolder(path: String) {
        require(pieces(path).isNotEmpty()) { "不能删除文档库根目录" }
        val directory = FileAttributes.FILE_ATTRIBUTE_DIRECTORY.value
        val link = FileAttributes.FILE_ATTRIBUTE_REPARSE_POINT.value
        val parent = path.substringBeforeLast('/', "")
        val entry = disk.list(key(parent)).singleOrNull { it.fileName == path.substringAfterLast('/') }
        check(entry != null && (entry.fileAttributes and directory) != 0L &&
            (entry.fileAttributes and link) == 0L) { "文件夹已变化或是链接，请刷新" }

        // Collect and validate every child before removing anything. Never
        // recurse through a junction or remove new arrivals during traversal.
        val folders = mutableListOf(path)
        val files = mutableListOf<String>()
        var index = 0
        while (index < folders.size) {
            val dir = folders[index++]
            for (item in disk.list(key(dir))) {
                val name = item.fileName
                if (name == "." || name == "..") continue
                val child = dir + "/" + validName(name)
                check((item.fileAttributes and link) == 0L) { "包含链接，未删除文件夹" }
                if ((item.fileAttributes and directory) != 0L) folders.add(child) else files.add(child)
            }
        }
        try {
            for (file in files) disk.rm(key(file))
            for (dir in folders.asReversed()) disk.rmdir(key(dir), false)
        } catch (e: Exception) {
            throw IOException("文件夹删除未完成，请刷新并检查剩余内容", e)
        }
    }
}
