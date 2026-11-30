require "garnet-ecs"
require "garnet-math"
require "garnet-scene"
require "garnet-scene-data"

module Garnet::Behaviors
  # Pure data component for an NPC or creature patrolling a list of 3D waypoints
  # with collision avoidance, terrain/deck ground snapping, and optional pauses.
  @[Garnet::SceneData::Component(id: "garnet.behavior.waypoint_patrol", version: 1,
    label: "Waypoint Patrol", category: "AI",
    description: "Walks between authored 3D waypoints with obstacle avoidance and dwell pauses")]
  struct WaypointPatrol < Garnet::Component
    include Garnet::SceneData::Authored
    alias V = Garnet::Math::Vec3

    @[Garnet::SceneData::Property(label: "Waypoints")]
    getter waypoints : Array(V) = [] of V

    @[Garnet::SceneData::Property(min: 0.1, max: 30.0, label: "Speed")]
    getter speed : Float32 = 2.4_f32

    @[Garnet::SceneData::Property(min: 0.0, max: 30.0, label: "Pause (s)")]
    getter pause_seconds : Float32 = 1.6_f32

    @[Garnet::SceneData::Property(min: 0.1, max: 5.0, label: "Arrival Radius")]
    getter arrival_radius : Float32 = 0.45_f32

    @[Garnet::SceneData::Property(min: 0.1, max: 5.0, label: "Collider Radius")]
    getter radius : Float32 = 0.42_f32

    @[Garnet::SceneData::Property(label: "Loop")]
    getter? loop : Bool = true

    @[Garnet::SceneData::Property(label: "Ping Pong")]
    getter? ping_pong : Bool = false

    @[Garnet::SceneData::Property(label: "Paused")]
    getter? paused : Bool = false

    # Runtime-owned state (preserved across live SceneData edits!)
    getter target_index : Int32 = 0
    getter step_dir : Int32 = 1
    getter wait_timer : Float32 = 0.0_f32
    getter? moving : Bool = false

    def initialize(@waypoints = [] of V, @speed = 2.4_f32, @pause_seconds = 1.6_f32,
                   @arrival_radius = 0.45_f32, @radius = 0.42_f32,
                   @loop = true, @ping_pong = false, @paused = false,
                   @target_index = 0, @step_dir = 1, @wait_timer = 0.0_f32, @moving = false)
    end

    def with_runtime(*, target_index : Int32 = @target_index, step_dir : Int32 = @step_dir,
                     wait_timer : Float32 = @wait_timer, moving : Bool = @moving,
                     paused : Bool = @paused) : self
      WaypointPatrol.new(@waypoints, @speed, @pause_seconds, @arrival_radius, @radius,
        @loop, @ping_pong, paused, target_index, step_dir, wait_timer, moving)
    end
  end

  # Swappable plugin driving `WaypointPatrol` entities across `CollisionWorld3D`.
  class WaypointPatrolPlugin
    include Garnet::Plugin
    alias S = Garnet::Scene::Components
    alias V = Garnet::Math::Vec3

    @scene = Garnet::Scene.new

    def build(world : Garnet::World) : Nil
      world.resource(Garnet::Scene::CollisionWorld3D) { Garnet::Scene::CollisionWorld3D.new }
      world.schedule.add(:update, order: 12, name: "garnet.behaviors.waypoint_patrol") do |w, seconds|
        dt = seconds.clamp(0_f32, 0.05_f32)
        next if dt <= 0_f32
        collision = w.resource(Garnet::Scene::CollisionWorld3D)

        updates = [] of Tuple(Garnet::Entity, WaypointPatrol, S::Transform3D?, S::Flipbook3D?)
        w.query(WaypointPatrol, S::Transform3D) do |entity, patrol, _|
          next if entity.dead? || patrol.waypoints.empty?
          if patrol.paused?
            fb = entity[S::Flipbook3D]?.try(&.with_playback(frame: 0, playing: false))
            updates << {entity, patrol.with_runtime(moving: false), nil, fb}
            next
          end

          idx = patrol.target_index.clamp(0, patrol.waypoints.size - 1)
          if patrol.wait_timer > 0_f32
            rem = {patrol.wait_timer - dt, 0_f32}.max
            fb = entity[S::Flipbook3D]?.try(&.with_playback(frame: 0, playing: false))
            updates << {entity, patrol.with_runtime(wait_timer: rem, moving: false), nil, fb}
            next
          end

          pos = @scene.world_position_3d(entity)
          goal = patrol.waypoints[idx]
          dx = goal.x - pos.x
          dz = goal.z - pos.z
          dist = ::Math.sqrt(dx * dx + dz * dz).to_f32

          if dist <= patrol.arrival_radius
            next_idx, next_dir = advance_waypoint(idx, patrol.step_dir, patrol.waypoints.size, patrol.loop?, patrol.ping_pong?)
            fb = entity[S::Flipbook3D]?.try(&.with_playback(frame: 0, playing: false))
            updates << {entity, patrol.with_runtime(target_index: next_idx, step_dir: next_dir, wait_timer: patrol.pause_seconds, moving: false), nil, fb}
            next
          end

          step = {patrol.speed * dt, dist}.min
          nx = pos.x + (dx / dist) * step
          nz = pos.z + (dz / dist) * step
          resolved = collision.resolve_xz(w, V.new(nx, pos.y, nz), patrol.radius, ignore: entity)
          gy = collision.sample_ground_y(w, resolved.x, resolved.z, pos.y)

          fb = entity[S::Flipbook3D]?.try do |f|
            row = if dx.abs > dz.abs
                    dx < 0_f32 ? f.left_row : f.right_row
                  else
                    dz < 0_f32 ? f.up_row : f.down_row
                  end
            f.with_playback(row: row, playing: true)
          end
          updates << {entity, patrol.with_runtime(target_index: idx, moving: true), S::Transform3D.new(resolved.x, gy, resolved.z), fb}
        end

        updates.each do |(entity, patrol, xform, fb)|
          entity << patrol
          entity << xform if xform
          entity << fb if fb
        end
      end
    end

    private def advance_waypoint(idx : Int32, dir : Int32, count : Int32, loop : Bool, ping_pong : Bool) : Tuple(Int32, Int32)
      return {0, 1} if count <= 1
      if ping_pong
        cand = idx + dir
        if cand >= count
          {count - 2, -1}
        elsif cand < 0
          {1, 1}
        else
          {cand, dir}
        end
      elsif loop
        {(idx + 1) % count, 1}
      else
        { {idx + 1, count - 1}.min, 1 }
      end
    end
  end
end
