package test.tests;

import js.node.Fs.Fs;
import js.node.Os;
import server.cache.Cache;
import server.cache.YtdlpCache;
import sys.FileSystem;
import utest.Assert;
import utest.Test;

class TestCache extends Test {
	function testEvictOldestFiles() {
		final dir = Fs.mkdtempSync('${Os.tmpdir()}/synctube-');
		final main = {
			isNoState: true,
			hasPlaylistUrl: (url:String) -> StringTools.endsWith(url, "/playing")
		};
		final cache = new Cache(cast main, dir);
		function add(name:String, data:String) {
			Fs.writeFileSync(cache.getFilePath(name), data);
			cache.add(name);
		}
		add("oldest", "123");
		add("playing", "12345");
		cache.add("missing");
		add("older", "1234");
		add("newest", "123456");

		Assert.isFalse(cache.removeOlderCache(cache.storageLimit + 1));
		Assert.isTrue(cache.isFileExists("oldest"));

		Assert.isTrue(cache.removeOlderCache(cache.storageLimit - 12));
		Assert.same(["newest", "playing"], cache.getCachedFiles());
		Assert.equals(11.0, cache.getUsedSpace());
		Assert.isFalse(cache.isFileExists("oldest"));
		Assert.isFalse(cache.isFileExists("older"));

		Assert.isFalse(cache.removeOlderCache(cache.storageLimit));
		Assert.same(["playing"], cache.getCachedFiles());
		Assert.isTrue(cache.isFileExists("playing"));
		FileSystem.deleteDirectory(dir);
	}

	function testYtdlpLargeFileSize() {
		final ytdlp = new YtdlpCache(null, null);
		final size = 2.5 * 1024 * 1024 * 1024;
		@:privateAccess {
			Assert.equals(size, ytdlp.estimateSize(cast {filesize_approx: size}));
			Assert.equals(size, ytdlp.estimateSize(cast {filesize: size}));
			Assert.equals(0.0, ytdlp.estimateSize(cast {}));
		}
	}

	function testYtdlpUrlValidation() {
		Assert.isNull(YtdlpCache.validateUrl("-test"));
		Assert.isNull(YtdlpCache.validateUrl("--flag=1"));
		Assert.isNull(YtdlpCache.validateUrl(""));

		final ftp = "ftp" + "://example.org/video.mp4";
		Assert.isNull(YtdlpCache.validateUrl(ftp));

		final local = "http" + "://localhost/video.mp4";
		final loopback = "http" + "://127.0.0.1:4200/";
		final lan = "http" + "://192.168.1.10/video.mp4";
		Assert.isNull(YtdlpCache.validateUrl(local));
		Assert.isNull(YtdlpCache.validateUrl(loopback));
		Assert.isNull(YtdlpCache.validateUrl(lan));

		final ok = "https" + "://example.org/video.mp4";
		Assert.equals(ok, YtdlpCache.validateUrl(ok));
	}
}
