package test.tests;

import Types.ProgressType;
import Types.WsEvent;
import Types.WsEventType;
import haxe.Json;
import haxe.Timer;
import js.lib.Promise;
import js.node.Http;
import js.npm.ws.WebSocket.WebSocket;
import server.Main;
import utest.Assert;
import utest.Async;
import utest.Test;

using StringTools;

@:access(server)
class TestServer extends Test {
	function checkStrictWebSocketRequests(server:Main, async:Async) {
		final client = new FakeClient(server.localIp, server.port);
		final invalid = [
			'null',
			'{"type":"Unknown"}',
			'{"type":"Message"}',
			'{"type":"Message","message":null}',
			'{"type":"Message","message":{"clientName":"","text":"x","extra":1}}',
			'{"type":"Message","message":{"clientName":"","text":"x","text":"y"}}',
			'{"type":"SetTime","setTime":{"time":1e999}}',
			'{"type":"GetTime"} []'
		];
		client.message().then(data -> {
			Assert.equals(Connected, data.type);
			client.name = data.connected.clientName;
			final replies = client.messages(invalid.length + 1);
			for (raw in invalid) client.ws.send(raw, null);
			client.ws.send('{"type":"Message","message":{"clientName":"","text":"ok"}}', null);
			return replies;
		}).then(replies -> {
			for (i in 0...invalid.length)
				Assert.equals(ServerMessage, replies[i].type, invalid[i]);
			final last = replies[invalid.length];
			Assert.equals(Message, last.type);
			Assert.equals("ok", last.message.text);
			Assert.equals(client.name, last.message.clientName);
			Assert.isFalse(Reflect.hasField(last, "login"));
			Assert.equals(1, server.messages.length);
			async.done();
		});
	}

	@:timeout(500)
	function testBadRequests(async:Async) {
		final server = new Main({loadState: false});
		server.onServerInited = () -> {
			final url = 'http://${server.localIp}:${server.port}';
			request('$url/你好，世界!@$^&*)_+-=', data -> {
				Assert.equals("File 你好，世界!@$^&*)_+-= not found.", data);
			});
			request('$url/Привет%00мир!', data -> {
				Assert.equals("File Приветмир! not found.", data);
			});
			request('$url/Ы%ы%00ы!', data -> {
				Assert.equals("<!DOCTYPE html>", splitLines(data)[1]);
			});
			request('$url/video/skins/default.php?dir_inc=/etc/passwd%00', data -> {
				var line = "File video/skins/default.php not found.";
				if (Sys.systemName() == "Windows") line = line.replace("/", "\\");
				Assert.equals(line, data);
			});
			request('$url/%20', data -> {
				Assert.equals("<!DOCTYPE html>", splitLines(data)[1]);
			});
			request('$url/build/../../server.js', data -> {
				Assert.equals("File server.js not found.", data);
			});
			request('$url/proxy?url=http://127.0.0.1:${server.port}/', data -> {
				Assert.isTrue(data.startsWith("Proxy error:"));
			});
			request('$url/?meh', data -> {
				Assert.equals("<!DOCTYPE html>", splitLines(data)[1]);
				checkStrictWebSocketRequests(server, async);
			});
		}
	}

	function splitLines(text:String):Array<String> {
		return ~/\r?\n/g.split(text);
	}

	@:timeout(2000)
	function testIncompleteUpload(async:Async) {
		final server = new Main({loadState: false});
		server.onServerInited = () -> {
			final client = new FakeClient(server.localIp, server.port);
			final url = "/cache/upload-test.mp4";
			client.message().then(data -> {
				Assert.equals(Connected, data.type);
				client.name = data.connected.clientName;
				return client.send({
					type: AddVideo,
					addVideo: {
						item: {
							url: url,
							title: "upload",
							author: "",
							duration: 30,
							isTemp: false,
							playerType: RawType,
							doCache: false,
							isIncomplete: true
						},
						atEnd: true
					}
				});
			}).then(data -> {
				Assert.equals(AddVideo, data.type);
				Assert.isTrue(data.addVideo.item.isIncomplete == true);
				Assert.equals(1, server.videoList.length);
				// uploads stream while incomplete, so they stay playable
				Assert.isTrue(server.videoList.getItem(0).isPlayable());
				return client.send({
					type: Progress,
					progress: {
						type: Uploading,
						ratio: 0.5,
						url: url
					}
				});
			}).then(data -> {
				Assert.equals(Progress, data.type);
				Assert.equals(ProgressType.Uploading, data.progress.type);
				Assert.equals(0.5, data.progress.ratio);
				return client.send({
					type: Progress,
					progress: {
						type: Completed,
						ratio: 1,
						url: url
					}
				});
			}).then(data -> {
				Assert.equals(Progress, data.type);
				Assert.equals(ProgressType.Completed, data.progress.type);
				Assert.isFalse(server.videoList.getItem(0).isIncomplete == true);
				async.done();
			});
		}
	}

	function request(url:String, onComplete:(data:String) -> Void):Void {
		Http.get(url, r -> {
			r.setEncoding("utf8");
			final data = new StringBuf();
			r.on("data", chunk -> data.add(chunk));
			r.on("end", _ -> onComplete(data.toString()));
		}).on("error", e -> trace(e));
	}

	@:timeout(2000)
	function testDoubleSkip(async:Async) {
		final server = new Main({loadState: false});
		server.onServerInited = () -> {
			final client = new FakeClient(server.localIp, server.port);
			var client2:FakeClient = null;

			client.message().then((data) -> {
				Assert.equals(Connected, data.type);
				Assert.equals(1, server.clients.length);
				client.name = data.connected.clientName;

				client2 = new FakeClient(server.localIp, server.port);
				client2.message().then(data -> {
					Assert.equals(Connected, data.type);
					client2.name = data.connected.clientName;
				});

				client.message();
			}).then(data -> {
				Assert.equals(UpdateClients, data.type);
				Assert.equals(2, server.clients.length);
				client.ws.once("message", (_, isBinary:Bool) -> Assert.isFalse(isBinary));
				client.send({
					type: AddVideo,
					addVideo: {
						item: {
							url: "url1",
							title: "1",
							author: "",
							duration: 30,
							isTemp: true,
							playerType: RawType,
							doCache: false
						},
						atEnd: true
					}
				});
			}).then(data -> {
				Assert.equals(AddVideo, data.type);
				client2.send({type: VideoLoaded});
				client.send({type: VideoLoaded});
			}).then(data -> {
				Assert.equals(VideoLoaded, data.type);
				client.send({
					type: SetLeader,
					setLeader: {
						clientName: client.name
					},
				});
			}).then(data -> {
				Assert.equals(SetLeader, data.type);
				client.send({
					type: SetTime,
					setTime: {
						time: 30
					},
				});
				// SetTime will not answer to leader request
				// wait for second client data
				client2.messages(2);
			}).then(arr -> {
				Assert.equals(SetLeader, arr[0].type);
				Assert.equals(SetTime, arr[1].type);
				final p = client.messages(2);
				client.ws.send(Json.stringify({
					type: SetLeader,
					setLeader: {
						clientName: ""
					}
				}), null);
				p;
			}).then(arr -> {
				Assert.equals(SetLeader, arr[0].type);
				Assert.equals(Play, arr[1].type);
				Timer.delay(() -> {
					client2.send({type: GetTime});
					client2.send({
						type: AddVideo,
						addVideo: {
							item: {
								url: "url2",
								title: "2",
								author: "",
								duration: 30,
								isTemp: true,
								playerType: RawType,
								doCache: false
							},
							atEnd: true
						}
					});
				}, 50);
				client.send({type: GetTime});
			}).then(data -> {
				Assert.equals(AddVideo, data.type);
				client.message(); // single skip after 1s
			}).then(data -> {
				Assert.equals(SkipVideo, data.type);
				Assert.equals(1, server.videoList.length);
				Assert.equals("url2", server.videoList.getItem(0).url);
				Timer.delay(() -> {
					client.send({
						type: Message,
						message: {
							clientName: "",
							text: "Привет 🌷"
						}
					});
				}, 50);
				client.message();
			}).then(data -> {
				Assert.equals(Message, data.type);
				Assert.equals("Привет 🌷", data.message.text);
				async.done();
			});
		}
	}

	@:timeout(2000)
	function testClientIpProxyResolution(async:Async) {
		final server = new Main({loadState: false});
		server.onServerInited = () -> {
			final reqFromLocalProxy:Dynamic = {
				socket: {remoteAddress: "127.0.0.1"},
				headers: {"x-forwarded-for": "1.1.1.1, 8.8.8.8, 10.0.0.2"}
			};
			final reqFromPublic:Dynamic = {
				socket: {remoteAddress: "8.8.4.4"},
				headers: {"x-forwarded-for": "127.0.0.1"}
			};

			// always uses socket.remoteAddress
			server.config.allowProxyIps = false;
			Assert.equals("127.0.0.1", server.clientIp(reqFromLocalProxy));
			Assert.equals("8.8.4.4", server.clientIp(reqFromPublic));

			// trusts XFF only from private/loopback peer and picks rightmost non-private IP
			server.config.allowProxyIps = true;
			Assert.equals("8.8.8.8", server.clientIp(reqFromLocalProxy));
			Assert.equals("8.8.4.4", server.clientIp(reqFromPublic));

			async.done();
		}
	}

	function checkReconnect(server:Main, original:FakeClient, async:Async) {
		final old = server.clients[0];
		final url = 'ws://${server.localIp}:${server.port}/?uuid=${old.uuid}';
		final replacement = new WebSocket(url);
		replacement.once("message", _ -> original.ws.close());
		old.ws.once("close", () -> {
			Assert.equals(1, server.clients.length);
			Assert.equals(0, server.freeIds.length);
			final logs = server.logger.getLogs();
			Assert.equals(1, logs.filter(e -> e.event.type == Disconnected).length);
			final next = new FakeClient(server.localIp, server.port);
			next.message().then(data -> {
				Assert.equals("Guest 1", data.connected.clients[0].name);
				Assert.equals("Guest 2", data.connected.clientName);
				async.done();
			});
		});
	}

	@:timeout(2000)
	function testAdminDumpAndLogout(async:Async) {
		final server = new Main({loadState: false});
		server.onServerInited = () -> {
			server.addAdmin("boss", "secret123");
			final expectedHash = server.userList.admins[0].hash;

			final client = new FakeClient(server.localIp, server.port);
			client.message().then(data -> {
				Assert.equals(Connected, data.type);
				Assert.isFalse(server.clients[0].isAdmin);
				return client.send({
					type: Login,
					login: {
						clientName: "boss",
						passHash: expectedHash
					}
				});
			}).then(data -> {
				Assert.equals(Login, data.type);
				Assert.isTrue(server.clients[0].isAdmin);
				// Dump sends 2 ServerMessages + Dump event
				client.ws.send(Json.stringify({type: Dump}), null);
				return client.messages(3);
			}).then(arr -> {
				final dumpMsg = arr[2];
				Assert.equals(Dump, dumpMsg.type);
				Assert.isFalse(dumpMsg.dump.data.contains(expectedHash));
				return client.send({
					type: SetLeader,
					setLeader: {
						clientName: "boss"
					}
				});
			}).then(data -> {
				Assert.equals(SetLeader, data.type);
				Assert.isTrue(server.clients[0].isLeader);
				final replies = client.messages(2);
				client.ws.send(Json.stringify({type: Logout}), null);
				return replies;
			}).then(replies -> {
				Assert.equals(Logout, replies[0].type);
				Assert.equals(0, replies[0].logout.clients[0].group);
				Assert.equals(SetLeader, replies[1].type);
				Assert.equals("", replies[1].setLeader.clientName);
				final guest = server.clients[0];
				Assert.isFalse(guest.isUser);
				Assert.isFalse(guest.isAdmin);
				Assert.isFalse(guest.isLeader);
				return client.send({type: ClearChat});
			}).then(data -> {
				Assert.equals(ServerMessage, data.type);
				Assert.equals("accessError|clearChat", data.serverMessage.textId);
				checkReconnect(server, client, async);
			});
		}
	}
}

class FakeClient {
	public final ws:WebSocket;
	public var name = "Unknown";

	public function new(ip:String, port:Int, ?headers:Dynamic) {
		ws = headers == null ? new WebSocket('ws://$ip:$port') : new WebSocket('ws://$ip:$port',
			cast {
				headers: headers});
	}

	public function open() {
		final promise = new Promise((resolve, reject) -> {
			ws.once("open", _ -> resolve(_));
			ws.once("error", err -> reject(err));
		});
		return promise;
	}

	// Warning: promise chain skips several fast sent messages
	public function message() {
		final promise = new Promise((resolve, reject) -> {
			ws.once("message", data -> {
				final data:WsEvent = Json.parse(data);
				resolve(data);
			});
		});
		return promise;
	}

	public function messages(count:Int) {
		var arr:Array<WsEvent> = [];
		final promise = new Promise((resolve, reject) -> {
			function onMessage(data:String):Void {
				final data:WsEvent = Json.parse(data);
				arr.push(data);
				count--;
				if (count == 0) {
					ws.off("message", onMessage);
					resolve(arr);
				}
			}
			ws.on("message", onMessage);
		});
		return promise;
	}

	public function send(data:WsEvent) {
		ws.send(Json.stringify(data), null);
		return message();
	}

	public function wait(ms:Int) {
		final promise = new Promise((resolve, reject) -> {
			Timer.delay(() -> resolve(null), ms);
		});
		return promise;
	}
}
