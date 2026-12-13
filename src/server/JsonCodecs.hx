package server;

import Types.WsEvent;
import khm.JsonCodec;
import khm.JsonCodec.JsonDecoder;

typedef SetupAdminRequest = {
	name:String,
	password:String,
	passwordConfirmation:String,
}

typedef SetupJson = JsonDecoder<SetupAdminRequest>;
typedef WsJson = JsonCodec<WsEvent>;
