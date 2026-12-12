// All mutations target the disposable loopback share created by smb-smoke.sh.
import io.mistnote.mistnote.NasStore;
import io.mistnote.mistnote.Changed;
import io.mistnote.mistnote.StorageWorkers;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.security.MessageDigest;
import java.util.Arrays;
import java.util.Map;
import java.nio.charset.StandardCharsets;

class SmbSmoke {
    static void checkLocalDuringNetworkWait() throws Exception {
        var started = new CountDownLatch(1);
        var unblock = new CountDownLatch(1);
        var localDone = new CountDownLatch(1);
        var nextRemote = new CountDownLatch(1);
        try (var workers = new StorageWorkers()) {
            workers.execute(false, () -> {
                started.countDown();
                try { unblock.await(); }
                catch (InterruptedException ex) { Thread.currentThread().interrupt(); }
            });
            if (!started.await(2, TimeUnit.SECONDS)) throw new AssertionError("network worker");
            workers.execute(false, nextRemote::countDown);
            workers.execute(true, localDone::countDown);
            if (!localDone.await(2, TimeUnit.SECONDS)) throw new AssertionError("local blocked by SMB");
            if (nextRemote.getCount() != 1) throw new AssertionError("SMB operation reordered");
            unblock.countDown();
            if (!nextRemote.await(2, TimeUnit.SECONDS)) throw new AssertionError("SMB did not resume");
            System.out.println("Workers OK: local completed while SMB was blocked; SMB stayed serial.");
        } finally {
            unblock.countDown();
        }
    }

    static byte[] hash(byte[] bytes) throws Exception {
        return MessageDigest.getInstance("SHA-256").digest(bytes);
    }

    public static void main(String[] args) throws Exception {
        if (args[0].equals("--guest-only")) {
            var guest = Map.of("host","127.0.0.1","port","445","user","","domain","","password","");
            var names = NasStore.shares(guest);
            if (!names.equals(java.util.List.of(args[1]))) throw new AssertionError("unexpected guest shares");
            var config = new java.util.HashMap<>(guest);
            config.put("share", names.get(0));
            config.put("root", "");
            var session = new NasStore(config);
            try {
                session.list("");
                System.out.println("Guest OK: single share discovered, connected and listed read-only.");
            } finally {
                session.dispose();
            }
            return;
        }
        checkLocalDuringNetworkWait();
        var settings = Map.of(
            "host","127.0.0.1","port",args[0],"share","mist","root","",
            "user","misttest","domain","","password",System.getenv("TEST_SECRET"));
        if (!NasStore.shares(settings).equals(java.util.List.of("mist", "public")))
            throw new AssertionError("visible disk shares");
        System.out.println("Shares OK: multiple shares, hidden and IPC excluded.");
        var store = new NasStore(settings);
        var original = "笔记/初稿.md";
        var renamed = "笔记/新名字.md";
        var bytes = "# 测试\n内容\n".getBytes(StandardCharsets.UTF_8);
        var modified = "# 修改后\n".getBytes(StandardCharsets.UTF_8);
        try {
            store.create("笔记",true,new byte[0]);
            store.create(original,false,bytes);
            if(!Arrays.equals(store.read(original),bytes)) throw new AssertionError("initial read");
            store.save(original,hash(bytes),modified);
            try {
                store.save(original,hash(bytes),bytes);
                throw new AssertionError("stale write");
            } catch (Exception e) {
                if (!(e instanceof Changed)) throw e;
            }
            if(!Arrays.equals(store.read(original),modified)) throw new AssertionError("lost update");
            store.move(original,renamed,hash(modified));
            var listing = store.list("笔记");
            if(listing.size()!=1 || !listing.get(0).getName().equals("新名字.md")) {
                for(var entry: listing) System.err.println(entry.getName());
                throw new AssertionError("directory contents");
            }
            store.delete(renamed,hash(modified));
            if(!store.list("笔记").isEmpty())throw new AssertionError("delete");
            System.out.println("SMB OK: create, read, verified replacement, conflict, move, list, delete.");
            store.create("笔记/子目录", true, new byte[0]);
            store.create("笔记/子目录/内容.md", false, bytes);
            store.create("笔记/.hidden", false, bytes);
            store.create("笔记2", true, new byte[0]);
            store.create("笔记2/保留.md", false, modified);
            try {
                store.renameFolder("笔记", "笔记2");
                throw new AssertionError("folder overwrite");
            } catch (com.hierynomus.mssmb2.SMBApiException expected) {
                if(!expected.getMessage().contains("COLLISION")) throw expected;
            }
            store.renameFolder("笔记", "新笔记");
            if(!Arrays.equals(store.read("新笔记/子目录/内容.md"),bytes)) throw new AssertionError("folder rename");
            try {
                store.deleteFolder("");
                throw new AssertionError("root delete");
            } catch (IllegalArgumentException expected) { }
            store.deleteFolder("新笔记");
            if(store.list("").stream().anyMatch(e -> e.getName().equals("新笔记") || e.getName().equals("笔记"))
                    || !Arrays.equals(store.read("笔记2/保留.md"),modified))
                throw new AssertionError("recursive delete or sibling");
            store.deleteFolder("笔记2");
            System.out.println("Folders OK: rename, no overwrite, recursive delete, sibling and root protection.");
        } finally {
            store.dispose();
        }
    }
}
