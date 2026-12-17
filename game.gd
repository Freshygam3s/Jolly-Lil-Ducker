class_name Game
extends Node3D
## Multiplayer: the host/join menu, and a duck for everybody who is in the game.
## Put game.tscn in a map, plus some Marker3Ds in the group "spawn_point" for the
## places where ducks appear (they face the marker's -Z).
##
## One player hosts and plays along, the others connect to them. The host decides who
## is in the game. Everybody moves their own duck and tells the others about it, see
## net_move in player.gd and the MultiplayerSynchronizer in Player.tscn.
##
## The host also puts everybody in a random team, but keeps the teams equally big.

const PLAYER_SCENE := preload("res://Player.tscn")
## UDP. To play over the internet the host has to forward this port in their router.
const PORT := 24545
const MAX_PLAYERS := 8
const JOIN_TIMEOUT := 8.0
const SETTINGS_FILE := "user://multiplayer.cfg"

## Going back to the menu reloads the map; this is what the menu says afterwards.
static var _notice := ""

@onready var _players: Node3D = $Players
@onready var _spawner: MultiplayerSpawner = $Spawner
@onready var _camera_pivot: Node3D = $MenuCamera
@onready var _main_menu: Control = %MainMenu
@onready var _name_edit: LineEdit = %NameEdit
@onready var _address_edit: LineEdit = %AddressEdit
@onready var _host_button: Button = %HostButton
@onready var _join_button: Button = %JoinButton
@onready var _status: Label = %Status
@onready var _pause_menu: Control = %PauseMenu
@onready var _pause_info: Label = %PauseInfo
@onready var _messages: VBoxContainer = %Messages
@onready var _connection: Label = %Connection

var _playing := false
var _joining := false
var _next_check := 0.0


func _ready() -> void:
	_spawner.spawn_function = _make_player
	_players.child_entered_tree.connect(_on_player_added)
	multiplayer.connected_to_server.connect(_on_connected)
	multiplayer.connection_failed.connect(_on_join_failed)
	multiplayer.server_disconnected.connect(_on_host_gone)
	multiplayer.peer_connected.connect(_on_peer_connected)
	multiplayer.peer_disconnected.connect(_on_peer_left)

	_host_button.pressed.connect(host)
	_join_button.pressed.connect(_on_join_pressed)
	_address_edit.text_submitted.connect(func(_text: String) -> void: _on_join_pressed())
	%QuitButton.pressed.connect(get_tree().quit)
	%ResumeButton.pressed.connect(_resume)
	%LeaveButton.pressed.connect(leave)

	var settings := ConfigFile.new()
	settings.load(SETTINGS_FILE) # nothing there the first time
	_name_edit.text = settings.get_value("player", "name", "")
	_address_edit.text = settings.get_value("player", "address", "")
	_status.text = _notice
	_notice = ""
	_pause_menu.hide()
	_main_menu.show()
	_host_button.grab_focus()
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


func _process(delta: float) -> void:
	if _playing:
		_pause_menu.visible = Input.mouse_mode != Input.MOUSE_MODE_CAPTURED
		_next_check -= delta
		if _next_check <= 0.0:
			_next_check = 0.5
			_show_connection()
	else:
		_camera_pivot.rotate_y(delta * 0.06)


## Frames per second, and how long a message to the host and back takes. The host sees
## the slowest player's. Low fps = the computer is slow, high ping = the network is.
func _show_connection() -> void:
	_connection.text = "%d fps" % Engine.get_frames_per_second()
	var enet := multiplayer.multiplayer_peer as ENetMultiplayerPeer
	if enet == null:
		return
	var ping := -1.0
	for id in multiplayer.get_peers():
		if multiplayer.is_server() or id == 1:
			ping = maxf(ping, enet.get_peer(id).get_statistic(ENetPacketPeer.PEER_ROUND_TRIP_TIME))
	if ping >= 0.0:
		_connection.text += "   ping %d ms" % ping


func _input(event: InputEvent) -> void:
	# Esc opens the pause menu by letting go of the mouse (player.gd), and closes it here
	if _playing and _pause_menu.visible and event.is_action_pressed("ui_cancel"):
		_resume()
		get_viewport().set_input_as_handled()


func _resume() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


# ---------------------------------------------------------------- hosting and joining

func host() -> void:
	if _joining or _playing:
		return
	var peer := ENetMultiplayerPeer.new()
	if peer.create_server(PORT, MAX_PLAYERS - 1) != OK:
		_status.text = "Couldn't host. Is this computer already hosting a game?"
		return
	_save_settings()
	multiplayer.multiplayer_peer = peer
	_add_player(1, _name_edit.text)


func join(address: String) -> void:
	if _joining or _playing:
		return
	if address == "":
		address = "127.0.0.1" # a second game on the same computer
	var peer := ENetMultiplayerPeer.new()
	if peer.create_client(address, PORT) != OK:
		_status.text = "That address doesn't work."
		return
	_save_settings()
	multiplayer.multiplayer_peer = peer
	_joining = true
	_host_button.disabled = true
	_join_button.text = "Cancel"
	_status.text = "Connecting to %s..." % address

	await get_tree().create_timer(JOIN_TIMEOUT).timeout
	if _joining and multiplayer.multiplayer_peer == peer:
		_on_join_failed()


func _on_join_pressed() -> void:
	if _joining:
		_stop_joining("")
	else:
		join(_address_edit.text.strip_edges())


func _on_connected() -> void:
	_rpc_register.rpc_id(1, _name_edit.text)


func _on_join_failed() -> void:
	_stop_joining("Couldn't join. Check the address, and that the host is in the game.")


func _stop_joining(reason: String) -> void:
	_joining = false
	_disconnect()
	_host_button.disabled = false
	_join_button.text = "Join"
	_status.text = reason


func _on_host_gone() -> void:
	if _playing:
		leave("The host left the game.")
	else:
		_on_join_failed()


## Back to the menu. If you're the host, the game ends for everybody.
func leave(notice := "") -> void:
	if not _playing:
		return
	_playing = false
	_notice = notice
	# not in the middle of whatever network message brought us here
	(func() -> void:
		_disconnect()
		get_tree().reload_current_scene()).call_deferred()


func _disconnect() -> void:
	multiplayer.multiplayer_peer.close()
	multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()


func _save_settings() -> void:
	var settings := ConfigFile.new()
	settings.set_value("player", "name", _name_edit.text)
	settings.set_value("player", "address", _address_edit.text)
	settings.save(SETTINGS_FILE)


# ---------------------------------------------------------------- players

## A new player tells the host their name, and gets a duck.
@rpc("any_peer", "call_remote", "reliable")
func _rpc_register(player_name: String) -> void:
	if not multiplayer.is_server():
		return
	var id := multiplayer.get_remote_sender_id()
	if not _players.has_node(str(id)):
		_add_player(id, player_name)
		# the spawner only knows the teams everybody started in
		for player: Player in _players.get_children():
			_rpc_set_team.rpc_id(id, String(player.name), player.team)


## Host only. The spawner makes the duck for everybody, also for those who join later.
func _add_player(id: int, wanted_name: String) -> void:
	var player_name := _free_name(wanted_name)
	var team := _pick_team()
	_spawner.spawn([id, player_name, free_spawn_point(), team])
	if id != 1:
		_rpc_message.rpc("%s joined the %s" % [player_name, Player.TEAM_NAMES[team]])


## Runs for everybody, with what was given to spawn().
func _make_player(data: Array) -> Node:
	var player: Player = PLAYER_SCENE.instantiate()
	player.name = str(data[0]) # player.gd uses this to know whose duck it is
	player.player_name = data[1]
	player.transform = data[2]
	player.team = data[3]
	return player


func _on_player_added(player: Node) -> void:
	if player.name != str(multiplayer.get_unique_id()):
		return
	_joining = false
	_playing = true
	_main_menu.hide()
	if multiplayer.is_server():
		_pause_info.text = "Others on your network can join with:\n" + "\n".join(_local_addresses())
	else:
		_pause_info.text = ""


## By default ENet skips more and more position updates when the delay varies a lot, as
## it does on Wi-Fi. There are so few of them that it's better to send them all.
func _on_peer_connected(id: int) -> void:
	var enet := multiplayer.multiplayer_peer as ENetMultiplayerPeer
	if enet and (multiplayer.is_server() or id == 1): # others are reached through the host
		enet.get_peer(id).throttle_configure(5000, 2, 0)


func _on_peer_left(id: int) -> void:
	if not multiplayer.is_server():
		return
	var player := _players.get_node_or_null(str(id)) as Player
	if player:
		_rpc_message.rpc("%s left" % player.player_name)
		_players.remove_child(player) # the spawner removes it for everybody
		player.queue_free()
		_balance_teams()


# ---------------------------------------------------------------- teams

func _team_members(team: int) -> Array[Player]:
	var members: Array[Player] = []
	for player: Player in _players.get_children():
		if player.team == team:
			members.append(player)
	return members


## A random one of the smallest teams.
func _pick_team() -> int:
	var sizes: Array = range(Player.TEAM_NAMES.size()).map(func(team: int) -> int:
		return _team_members(team).size())
	return range(sizes.size()).filter(func(team: int) -> bool:
		return sizes[team] == sizes.min()).pick_random()


## Somebody left: if that made the teams unfair, a random player switches. Otherwise
## you could end up with only teammates and nobody to duck.
func _balance_teams() -> void:
	var smallest := _pick_team()
	for team in Player.TEAM_NAMES.size():
		var members := _team_members(team)
		if members.size() - _team_members(smallest).size() >= 2:
			var player: Player = members.pick_random()
			_rpc_set_team.rpc(String(player.name), smallest)
			_rpc_message.rpc("%s switched to the %s" % [player.player_name, Player.TEAM_NAMES[smallest]])
			return


## Runs for everybody.
@rpc("authority", "call_local", "reliable")
func _rpc_set_team(id: String, team: int) -> void:
	var player := _players.get_node_or_null(id) as Player
	if player:
		player.team = team as Player.Team


## Tidies up a name somebody typed, and adds a number if it's taken.
func _free_name(wanted: String) -> String:
	var base := wanted.strip_escapes().strip_edges().left(16)
	if base == "":
		base = "Duck"
	var taken := _players.get_children().map(func(p: Player) -> String: return p.player_name)
	var result := base
	var number := 2
	while result in taken:
		result = "%s %d" % [base, number]
		number += 1
	return result


## Somewhere to appear, away from the other ducks. The first marker if there are none.
func free_spawn_point(who: Player = null) -> Transform3D:
	var points := get_tree().get_nodes_in_group("spawn_point")
	var others := _players.get_children().filter(func(p: Player) -> bool: return p != who and not p.dead)
	if points.is_empty():
		return Transform3D(Basis.IDENTITY, Vector3.UP * 0.2)
	if others.is_empty():
		return points[0].global_transform
	var room := func(point: Node3D) -> float:
		return others.map(func(p: Player) -> float:
			return p.global_position.distance_to(point.global_position)).min()
	points.sort_custom(func(a: Node3D, b: Node3D) -> bool: return room.call(a) > room.call(b))
	# one of the three best, so nobody knows where you'll be
	return points[randi() % mini(3, points.size())].global_transform


## The addresses of this computer that others could use: first the local network, then
## VPNs like Tailscale, which only work if the others are in the same VPN.
func _local_addresses() -> PackedStringArray:
	var found := PackedStringArray()
	var vpn := PackedStringArray()
	for address in IP.get_local_addresses():
		var parts := address.split(".")
		if parts.size() != 4:
			continue
		var second := parts[1].to_int()
		if address.begins_with("192.168.") or parts[0] == "10" \
				or (parts[0] == "172" and second >= 16 and second <= 31):
			found.append(address)
		elif parts[0] == "100" and second >= 64 and second <= 127:
			vpn.append(address + "  (VPN only)")
	found.append_array(vpn)
	if found.is_empty():
		found.append("(no network found)")
	return found


# ---------------------------------------------------------------- messages

@rpc("authority", "call_local", "reliable")
func _rpc_message(text: String) -> void:
	var label := Label.new()
	label.text = text
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	label.add_theme_constant_override("outline_size", 6)
	label.add_theme_color_override("font_outline_color", Color(0.06, 0.1, 0.18, 0.8))
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_messages.add_child(label)
	var t := label.create_tween()
	t.tween_interval(4.0)
	t.tween_property(label, "modulate:a", 0.0, 0.6)
	t.tween_callback(label.queue_free)
