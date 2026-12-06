extends Area2D
@onready var sprite: AnimatedSprite2D = $AnimatedSprite2D

func _on_body_entered(body):
	if body.is_in_group("Player"):
		queue_free()
