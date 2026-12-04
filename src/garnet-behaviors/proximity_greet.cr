require "garnet-ecs"
require "garnet-math"
require "garnet-scene"
require "garnet-scene-data/triggers"
require "./waypoint_patrol"

module Garnet::Behaviors
  # Pure data component that pauses an NPC's patrol, turns to face a nearby
  # player/actor, and fires an optional `SceneData::ActionLink(TriggerEvent)`.
  @[Garnet::SceneData::Component(id: "garnet.behavior.proximity_greet", version: 1,
    label: "Proximity Greet", category: "AI",
    description: "Turns to greet nearby actors, pauses patrol, and optionally fires an action")]
  struct ProximityGreet < Garnet::Component
    include Garnet::SceneData::Authored

    @[Garnet::SceneData::Property(min: 0.5, max: 30.0, label: "Greet Radius")]
    getter radius : Float32 = 3.2_f32

    @[Garnet::SceneData::Property(min: 0.0, max: 60.0, label: "Cooldown (s)")]
    getter cooldown : Float32 = 4.0_f32

    @[Garnet::SceneData::Property(label: "Pause Patrol")]
    getter? pause_patrol : Bool = true

    @[Garnet::SceneData::Property(slot: Garnet::SceneData::Triggers::EVENT, label: "On Greet")]
    getter on_greet : Garnet::SceneData::ActionLink(Garnet::SceneData::TriggerEvent)? = nil

    # Runtime-owned state
    getter? greeting : Bool = false
    getter cooldown_timer : Float32 = 0.0_f32

    def initialize(@radius = 3.2_f32, @cooldown = 4.0_f32, @pause_patrol = true,
                   @on_greet = nil, @greeting = false, @cooldown_timer = 0.0_f32)
    end

    def with_runtime(*, greeting : Bool = @greeting, cooldown_timer : Float32 = @cooldown_timer) : self
      ProximityGreet.new(@radius, @cooldown, @pause_patrol, @on_greet, greeting, cooldown_timer)
    end
  end

  # Swappable plugin evaluating `ProximityGreet` against active
  # `CharacterController3D` or `TriggerActor` entities.
  class ProximityGreetPlugin
    include Garnet::Plugin
    alias S = Garnet::Scene::Components
    alias V = Garnet::Math::Vec3

    @scene = Garnet::Scene.new

    def build(world : Garnet::World) : Nil
      world.schedule.add(:update, order: 11, name: "garnet.behaviors.proximity_greet") do |w, seconds|
        dt = seconds.clamp(0_f32, 0.05_f32)
        actors = [] of Tuple(Garnet::Entity, V)
        w.query(S::CharacterController3D, S::Transform3D) do |entity, _, _|
          actors << {entity, @scene.world_position_3d(entity)} unless entity.dead?
        end
        if actors.empty?
          w.query(Garnet::SceneData::TriggerActor, S::Transform3D) do |entity, _, _|
            actors << {entity, @scene.world_position_3d(entity)} unless entity.dead?
          end
        end

        instance = w.resource?(Garnet::SceneData::ActiveScene).try(&.instance)
        updates = [] of Tuple(Garnet::Entity, ProximityGreet, WaypointPatrol?, S::Flipbook3D?)
        events = [] of Tuple(Garnet::SceneData::ActionLink(Garnet::SceneData::TriggerEvent), Garnet::SceneData::TriggerEvent)

        w.query(ProximityGreet, S::Transform3D) do |entity, greet, _|
          next if entity.dead?
          pos = @scene.world_position_3d(entity)
          cd = {greet.cooldown_timer - dt, 0_f32}.max
          nearest : Tuple(Garnet::Entity, V, Float32)? = nil
          r2 = greet.radius * greet.radius
          actors.each do |(actor, apos)|
            next if actor.same?(entity)
            dx = apos.x - pos.x
            dz = apos.z - pos.z
            d2 = dx * dx + dz * dz
            if d2 <= r2 && (nearest.nil? || d2 < nearest.not_nil![2])
              nearest = {actor, apos, d2}
            end
          end

          if found = nearest
            actor, apos, _ = found
            dx = apos.x - pos.x
            dz = apos.z - pos.z
            fb = entity[S::Flipbook3D]?.try do |f|
              row = if dx.abs > dz.abs
                      dx < 0_f32 ? f.left_row : f.right_row
                    else
                      dz < 0_f32 ? f.up_row : f.down_row
                    end
              f.with_playback(row: row, frame: 0, playing: false)
            end
            patrol = greet.pause_patrol? ? entity[WaypointPatrol]?.try(&.with_runtime(paused: true, moving: false)) : nil
            if !greet.greeting? && cd <= 0_f32
              if link = greet.on_greet
                nid = entity[Garnet::SceneData::SceneNode]?.try(&.id) || "entity:#{entity.id}"
                events << {link, Garnet::SceneData::TriggerEvent.new(:enter, entity, nid, apos,
                  actor: actor, instance: instance, tag: "greet", world: w)}
              end
              cd = greet.cooldown
            end
            updates << {entity, greet.with_runtime(greeting: true, cooldown_timer: cd), patrol, fb}
          else
            patrol = (greet.greeting? && greet.pause_patrol?) ? entity[WaypointPatrol]?.try(&.with_runtime(paused: false)) : nil
            updates << {entity, greet.with_runtime(greeting: false, cooldown_timer: cd), patrol, nil} if greet.greeting? || cd != greet.cooldown_timer
          end
        end

        updates.each do |(entity, greet, patrol, fb)|
          entity << greet
          entity << patrol if patrol
          entity << fb if fb
        end
        events.each { |(link, ev)| link.call(ev) }
      end
    end
  end
end
