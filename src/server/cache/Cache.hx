package server.cache;

import haxe.io.Path;
import js.node.Fs.Fs;
import sys.FileSystem;

class Cache {
	public final notEnoughSpaceErrorText = "Error: Not enough free space on server or file size is out of cache storage limit.";

	public final isYtReady = false;

	/** In bytes **/
	public var storageLimit(default, null):Float = 3.0 * 1024 * 1024 * 1024;

	final main:Main;

	public final cacheDir:String;
	public final freeSpaceBlock = 10 * 1024 * 1024; // 10MB

	final cachedFiles:Array<String> = [];
	var ytdlpCache:YtdlpCache;
	var youtubeCache:YoutubeCache;
	var rawCache:RawCache;

	public function new(main:Main, cacheDir:String) {
		this.main = main;
		this.cacheDir = cacheDir;
		Utils.ensureDir(cacheDir);
		ytdlpCache = new YtdlpCache(main, this);
		youtubeCache = new YoutubeCache(main, this, ytdlpCache);
		rawCache = new RawCache(main, this);
		isYtReady = ytdlpCache.checkYtDeps();
		if (isYtReady) {
			ytdlpCache.cleanInputFiles();
			if (!main.isNoState) ytdlpCache.checkUpdate();
		}
	}

	public function getCachedFiles():Array<String> {
		return cachedFiles;
	}

	public function setCachedFiles(names:Array<String>) {
		cachedFiles.resize(0);
		for (name in names) cachedFiles.push(name);

		removeUntrackedFiles();
	}

	function removeUntrackedFiles():Void {
		final names = FileSystem.readDirectory(cacheDir);
		for (name in names) {
			if (name.startsWith(".")) continue;
			if (FileSystem.isDirectory('$cacheDir/$name')) continue;
			if (cachedFiles.contains(name)) continue;
			trace('Remove untracked cache $name');
			remove(name);
		}
	}

	public function log(client:Client, msg:String):Void {
		trace(msg);
		main.serverMessage(client, msg);
	}

	public function logByName(clientName:String, msg:String):Void {
		trace(msg);
		final client = main.clients.getByName(clientName) ?? return;
		main.serverMessage(client, msg);
	}

	public function logWithAdmins(client:Client, msg:String):Void {
		log(client, msg);
		final admins = main.clients.filter(client -> client.isAdmin);
		for (admin in admins) {
			if (client != admin) main.serverMessage(admin, msg);
		}
	}

	public function cacheYoutubeVideo(client:Client, url:String, callbacks:CacheCallbacks) {
		youtubeCache.cacheYoutubeVideo(client, url, callbacks);
	}

	/** Site-specific extractor download via yt-dlp, no fallback. **/
	public function cacheYtdlpVideo(client:Client, url:String, callbacks:CacheCallbacks) {
		if (!isYtReady) {
			rawCache.cacheRawVideo(client, url, callbacks);
			return;
		}
		ytdlpCache.cacheVideo(client, url, callbacks);
	}

	/**
		use yt-dlp if a site-specific extractor supports the url, otherwise fallback to raw download.
	**/
	public function cacheRawVideo(client:Client, url:String, callbacks:CacheCallbacks) {
		if (!isYtReady) {
			rawCache.cacheRawVideo(client, url, callbacks);
			return;
		}
		ytdlpCache.checkUrlSupported(url, supported -> {
			if (supported) ytdlpCache.cacheVideo(client, url, callbacks);
			else rawCache.cacheRawVideo(client, url, callbacks);
		});
	}

	public function setStorageLimit(bytes:Float) {
		storageLimit = bytes.limitMin(0);
		getFreeDiskSpace(availSpace -> {
			final availSpace = (availSpace - freeSpaceBlock).limitMin(0);
			removeOlderCache();
			final freeSpace = getFreeSpace();
			if (availSpace < freeSpace) {
				// shrink limit lower than disk space
				storageLimit += availSpace - freeSpace;
				storageLimit = storageLimit.limitMin(0);
				removeOlderCache();
			}
		});
	}

	public function getFreeDiskSpace(callback:(availSpace:Float) -> Void):Void {
		final statfs = (Fs : Dynamic).statfs ?? {
			trace("Warning: no fs.statfs support in current nodejs version (needs v18+)");
			callback(storageLimit);
			return;
		}
		statfs(cacheDir, (err, stats) -> {
			if (err != null) {
				trace(err);
				callback(storageLimit);
				return;
			}
			callback(stats.bsize * stats.bavail);
		});
	}

	public function add(name:String) {
		if (!cachedFiles.contains(name)) {
			cachedFiles.unshift(name);
		}
	}

	public function remove(name:String):Void {
		removeFile(name);
		untrack(name);
	}

	public function exists(name:String):Bool {
		return cachedFiles.contains(name) && isFileExists(name);
	}

	/** Returns `true` if there is enough space to save `addFileSize` bytes. **/
	public function removeOlderCache(addFileSize:Float = 0):Bool {
		if (addFileSize > storageLimit) return false;
		final sizes = new Map<String, Float>();
		var space = getUsedSpace(addFileSize, sizes);
		for (name in cachedFiles.reversed()) {
			if (space <= storageLimit) break;
			// do not remove cached items that are in playlist
			if (main.hasPlaylistUrl(getFileUrl(name))) continue;
			try {
				remove(name);
			} catch (e) {
				continue;
			}
			space -= sizes[name];
		}
		return space < storageLimit;
	}

	function removeFile(name:String):Void {
		try {
			FileSystem.deleteFile(getFilePath(name));
		} catch (e:Dynamic) {
			if (e.code != "ENOENT") throw e;
		}
	}

	function untrack(name:String):Void {
		final i = cachedFiles.lastIndexOf(name);
		if (i >= 0) cachedFiles.splice(i, 1);
	}

	public function getFreeFileName(
		fullName = "video.mp4",
		?isReserved:(name:String) -> Bool
	):String {
		final baseName = Path.withoutDirectory(Path.withoutExtension(fullName));
		final ext = Path.extension(fullName);
		var i = 1;
		while (true) {
			final n = i == 1 ? "" : '$i';
			final name = '$baseName$n.$ext';
			if (!isFileExists(name) && (isReserved == null || !isReserved(name))) {
				return name;
			}
			i++;
		}
	}

	public function getFilePath(name:String):String {
		return '$cacheDir/$name';
	}

	public function getFileUrl(name:String):String {
		final folder = Path.withoutDirectory(cacheDir);
		return '/$folder/$name';
	}

	public function isFileExists(name:String):Bool {
		return FileSystem.exists(getFilePath(name));
	}

	public function findFile(callback:(name:String) -> Bool):Null<String> {
		final names = FileSystem.readDirectory(cacheDir);
		for (name in names) {
			if (callback(name)) return name;
		}
		return null;
	}

	public function getFreeSpace():Float {
		return storageLimit - getUsedSpace();
	}

	public function getUsedSpace(addFileSize:Float = 0, ?sizes:Map<String, Float>):Float {
		var total = addFileSize.limitMin(0);
		for (name in cachedFiles.reversed()) {
			final path = getFilePath(name);
			final size = try FileSystem.stat(path).size catch (e:Dynamic) {
				if (e.code != "ENOENT") throw e;
				untrack(name);
				continue;
			}
			if (sizes != null) sizes[name] = size;
			total += size;
		}
		return total;
	}
}
