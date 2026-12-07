extends CharacterBody2D

const SPEED = 125.0
const JUMP_VELOCITY = -275.0
const STAIRS_SPEED = 60.0
const STAIRS_UP_MULT := 2.0  # во сколько раз быстрее при подъёме
const STAIRS_GRACE := 0.15
const DIR_SWITCH_TIME := 0.1
const ALIGN_SPEED := 10.0
const REENTER_BLOCK := 0.3   # после принудительного выхода нельзя сразу войти снова
const FLOOR_LAYER = 1        # номер слоя плит

const ANCHOR_OFFSET_RIGHT := Vector2(0, 0)
const ANCHOR_OFFSET_LEFT := Vector2(0, 8)

const DEBUG := false          # поставьте false, чтобы отключить отладку

@onready var tile_layer: TileMapLayer = $"../TileMapLayer2"
@onready var anim = $Sprite2D

var climbing := false
var lost_time := 0.0
var current_dir := 0
var candidate_dir := 0
var candidate_time := 0.0
var anchor := Vector2.ZERO
var reenter_block := 0.0
var exit_armed := false      # принудительный выход включён только после схода с тайла выхода
var _dbg_timer := 0.0


func _physics_process(delta: float) -> void:
	reenter_block = max(0.0, reenter_block - delta)
	if climbing:
		_climb(delta)
	else:
		_walk(delta)


func _process(_delta: float) -> void:
	if DEBUG:
		queue_redraw()


func _draw() -> void:
	if not DEBUG:
		return
	var half := _half_height()
	var cs: CollisionShape2D = $CollisionShape2D
	var offsets = [
		Vector2(0, half - 1),
		Vector2(0, 0),
		Vector2(0, half - 8),
		Vector2(-6, half - 1),
		Vector2(6, half - 1),
	]
	for o in offsets:
		var data := _tile_at(o)
		var col := Color.RED
		if data and data.get_custom_data("is_stairs"):
			col = Color.GREEN
		if data and data.get_custom_data("stairs_exit"):
			col = Color.YELLOW
		draw_circle(to_local(cs.global_position + o), 1.5, col)


func _debug_print(reason: String) -> void:
	if not DEBUG:
		return
	print("[", reason, "] dir=", current_dir,
		" cand=", candidate_dir,
		" main=", main_point_dir(),
		" vert=", Input.get_axis("ui_down", "ui_up"),
		" onst=", on_stairs(),
		" exit=", touches_exit(), " armed=", exit_armed,
		" lost=", snappedf(lost_time, 0.01),
		" vel=", velocity,
		" pos=", global_position)


func _walk(delta: float) -> void:
	anim.speed_scale = 1.0
	if not is_on_floor():
		velocity += get_gravity() * delta

	if Input.is_action_just_pressed("ui_accept") and is_on_floor():
		velocity.y = JUMP_VELOCITY

	var direction := Input.get_axis("ui_left", "ui_right")
	if direction:
		velocity.x = direction * SPEED
		anim.flip_h = direction < 0
	else:
		velocity.x = move_toward(velocity.x, 0, SPEED)

	if reenter_block <= 0.0 and on_stairs() and Input.is_action_just_pressed("ui_up"):
		start_climbing()
		if climbing:
			return

	move_and_slide()

	if not is_on_floor() and velocity.y < 0:
		anim.play("new_animation_Jump")
	elif direction != 0:
		anim.play("new_animation_Walk")
	else:
		anim.play("new_animation_idle")


func _climb(delta: float) -> void:
	update_dir(delta)

	# Страховка: направления нет - выходим из подъёма, а не стоим на месте
	if current_dir == 0 and main_point_dir() == 0:
		_debug_print("no dir, exit climb")
		stop_climbing()
		reenter_block = 0.1
		return

	var vertical := Input.get_axis("ui_down", "ui_up")   # вверх = +1

	# Прыжок с лестницы по пробелу
	if Input.is_action_just_pressed("ui_accept"):
		jump_off_stairs()
		return

	# Включаем принудительный выход, когда игрок сошёл с тайла выхода
	var on_exit := touches_exit()
	if not exit_armed and not on_exit:
		exit_armed = true

	if vertical > 0 and exit_armed and on_exit:
		_debug_print("force_exit")
		force_exit()
		return

	if current_dir != 0 and vertical != 0:
		var dir := Vector2(current_dir, -1).normalized()
		var speed := STAIRS_SPEED
		if vertical > 0:
			speed *= STAIRS_UP_MULT
		velocity = dir * vertical * speed
		anim.flip_h = (current_dir * vertical) < 0
		anim.speed_scale = 2.0 if vertical > 0 else 1.0
		anim.play("new_animation_Walk")
	else:
		velocity = Vector2.ZERO
		anim.pause()
		if vertical != 0:
			_dbg_timer -= delta
			if _dbg_timer <= 0.0:
				_dbg_timer = 0.25
				_debug_print("STUCK")

	align_to_stairs(delta)
	var pos_before := global_position
	move_and_slide()

	# Скорость есть, а позиция не меняется - упёрлись в коллизию
	if DEBUG and velocity != Vector2.ZERO and global_position.distance_to(pos_before) < 0.01:
		_debug_print("BLOCKED by collision")

	if on_stairs():
		lost_time = 0.0
	else:
		lost_time += delta
		if lost_time > STAIRS_GRACE:
			_debug_print("lost stairs")
			stop_climbing()


func force_exit() -> void:
	stop_climbing()
	reenter_block = REENTER_BLOCK
	velocity = Vector2.ZERO


func jump_off_stairs() -> void:
	stop_climbing()
	reenter_block = 0.2   # чтобы сразу не зацепиться за лестницу обратно
	velocity.y = JUMP_VELOCITY
	velocity.x = Input.get_axis("ui_left", "ui_right") * SPEED


func align_to_stairs(delta: float) -> void:
	if current_dir == 0:
		return
	var normal := Vector2(current_dir, 1).normalized()
	var offset := (feet_position() - anchor).dot(normal)
	global_position -= normal * offset * min(1.0, ALIGN_SPEED * delta)


func set_anchor() -> void:
	var cell := tile_layer.local_to_map(tile_layer.to_local(feet_position()))
	anchor = tile_layer.to_global(tile_layer.map_to_local(cell))
	if current_dir > 0:
		anchor += ANCHOR_OFFSET_RIGHT
	else:
		anchor += ANCHOR_OFFSET_LEFT


func start_climbing() -> void:
	var d := main_point_dir()
	if d == 0:
		return   # направления нет, остаёмся в режиме ходьбы
	climbing = true
	lost_time = 0.0
	velocity = Vector2.ZERO
	current_dir = d
	candidate_dir = d
	candidate_time = 0.0
	exit_armed = not touches_exit()   # если вошли на тайле выхода, он пока не мешает
	set_anchor()
	set_collision_mask_value(FLOOR_LAYER, false)
	_debug_print("start_climbing")


func stop_climbing() -> void:
	climbing = false
	anim.speed_scale = 1.0
	set_collision_mask_value(FLOOR_LAYER, true)


func update_dir(delta: float) -> void:
	var d := main_point_dir()

	# Если направление потеряно (0), восстанавливаем сразу, без задержки
	if current_dir == 0 and d != 0:
		current_dir = d
		candidate_dir = d
		candidate_time = 0.0
		set_anchor()
		return

	if d == 0 or d == current_dir:
		candidate_dir = current_dir
		candidate_time = 0.0
		return
	if d == candidate_dir:
		candidate_time += delta
		if candidate_time >= DIR_SWITCH_TIME:
			current_dir = d
			candidate_time = 0.0
			set_anchor()
	else:
		candidate_dir = d
		candidate_time = 0.0


func _half_height() -> float:
	var cs: CollisionShape2D = $CollisionShape2D
	return cs.shape.height / 2.0


func feet_position() -> Vector2:
	var cs: CollisionShape2D = $CollisionShape2D
	return cs.global_position + Vector2(0, _half_height() - 1)


func _tile_at(offset: Vector2) -> TileData:
	var cs: CollisionShape2D = $CollisionShape2D
	var pos := cs.global_position + offset
	var cell := tile_layer.local_to_map(tile_layer.to_local(pos))
	return tile_layer.get_cell_tile_data(cell)


# Сначала центральные точки, затем боковые (±6)
func main_point_dir() -> int:
	var half := _half_height()
	var offsets = [
		Vector2(0, half - 1),
		Vector2(0, half - 8),
		Vector2(0, 0),
		Vector2(-6, half - 1),
		Vector2(6, half - 1),
	]
	for o in offsets:
		var data := _tile_at(o)
		if data and data.get_custom_data("is_stairs"):
			var d: int = data.get_custom_data("stairs_dir")
			if d != 0:
				return d
	return 0


func on_stairs() -> bool:
	var half := _half_height()
	var offsets = [
		Vector2(0, half - 1),
		Vector2(0, 0),
		Vector2(0, half - 8),
		Vector2(-6, half - 1),
		Vector2(6, half - 1),
	]
	for o in offsets:
		var data := _tile_at(o)
		if data and data.get_custom_data("is_stairs"):
			return true
	return false


func touches_exit() -> bool:
	var half := _half_height()
	var offsets = [
		Vector2(0, half - 1),
		Vector2(0, half - 8),
		Vector2(-6, half - 1),
		Vector2(6, half - 1),
	]
	for o in offsets:
		var data := _tile_at(o)
		if data and data.get_custom_data("stairs_exit"):
			return true
	return false
