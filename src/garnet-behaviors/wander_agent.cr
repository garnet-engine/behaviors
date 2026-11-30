require "garnet-ecs"
require "garnet-math"
require "garnet-scene"
require "garnet-scene-data"

module Garnet::Behaviors
  # Pure data component for an autonomous ambient creature (e.g. village cat,
  # harbor critter, townsfolk) that alternates between resting, idling, and
  # wandering around a home anchor while avoiding colliders.
  @[Garnet::SceneData::Component(id: "garnet.behavior.wander_agent", version: 1,
    label: "Wander Agent", category: "AI",
    description: "Autonomous idle/rest/wander locomotion within a home radius")]
  struct WanderAgent < Garnet::Component
    include Garnet::SceneData::Authored
    alias V = Garnet::Math::Vec3

    enum State
      Idle
      Rest
      Wander
    end

    @[Garnet::SceneData::Property(label: "Home")]
    getter home : V = V.new

    @[Garnet::SceneData::Property(min: 0.5, max: 60.0, label: "Roam Radius")]
    getter roam_radius : Float32 = 6.0_f32

    @[Garnet::SceneData::Property(min: 0.2, max: 20.0, label: "Speed")]
    getter speed : Float32 = 1.9_f32

    @[Garnet::SceneData::Property(min: 0.1, max: 5.0, label: "Collider Radius")]
    getter radius : Float32 = 0.35_f32

    @[Garnet::SceneData::Property(min: 0.2, max: 20.0, label: "Idle Min (s)")]
    getter idle_min : Float32 = 1.5_f32

    @[Garnet::SceneData::Property(min: 0.2, max: 30.0, label: "Idle Max (s)")]
    getter idle_max : Float32 = 4.5_f32

    @[Garnet::SceneData::Property(min: 0.0, max: 1000000.0, label: "Seed")]
    getter seed : Int32 = 101

    # Runtime-owned state
    getter state : State = State::Idle
    getter timer : Float32 = 1.5_f32
    getter goal : V = V.new
    getter rng_state : UInt32 = 0_u32

    def initialize(@home = V.new, @roam_radius = 6.0_f32, @speed = 1.9_f32, @radius = 0.35_f32,
                   @idle_min = 1.5_f32, @idle_max = 4.5_f32, @seed = 101,
                   @state = State::Idle, @timer = 1.5_f32, @goal = V.new, @rng_state = 0_u32)
    end

    def with_runtime(*, state : State = @state, timer : Float32 = @timer,
                     goal : V = @goal, rng_state : UInt32 = @rng_state) : self
      WanderAgent.new(@home, @roam_radius, @speed, @radius, @idle_min, @idle_max, @seed,
        state, timer, goal, rng_state)
    end
  end

  # Swappable plugin driving `WanderAgent` entities.
  class WanderAgentPlugin
    include Garnet::Plugin
    alias S = Garnet::Scene::Components
    alias V = Garnet::Math::Vec3

    @scene = Garnet::Scene.new

    def build(world : Garnet::World) : Nil
      world.resource(Garnet::Scene::CollisionWorld3D) { Garnet::Scene::CollisionWorld3D.new }
      world.schedule.add(:update, order: 13, name: "garnet.behaviors.wander_agent") do |w, seconds|
        dt = seconds.clamp(0_f32, 0.05_f32)
        next if dt <= 0_f32
        collision = w.resource(Garnet::Scene::CollisionWorld3D)

        updates = [] of Tuple(Garnet::Entity, WanderAgent, S::Transform3D?, S::Flipbook3D?)
        w.query(WanderAgent, S::Transform3D) do |entity, agent, _|
          next if entity.dead?
          pos = @scene.world_position_3d(entity)
          rng = agent.rng_state == 0_u32 ? (agent.seed.to_u32 ^ entity.object_id.to_u32! | 1_u32) : agent.rng_state
          timer = agent.timer - dt

          case agent.state
          in .idle?, .rest?
            if timer <= 0_f32
              r1, rng = next_f32(rng)
              r2, rng = next_f32(rng)
              r3, rng = next_f32(rng)
              if r1 < 0.65_f32
                angle = r2 * 6.2831853_f32
                dist = ::Math.sqrt(r3.to_f64).to_f32 * agent.roam_radius
                gx = agent.home.x + ::Math.cos(angle.to_f64).to_f32 * dist
                gz = agent.home.z + ::Math.sin(angle.to_f64).to_f32 * dist
                updates << {entity, agent.with_runtime(state: WanderAgent::State::Wander, timer: 4.5_f32, goal: V.new(gx, pos.y, gz), rng_state: rng), nil, nil}
              else
                next_state = agent.state.idle? ? WanderAgent::State::Rest : WanderAgent::State::Idle
                dur = agent.idle_min + r2 * {agent.idle_max - agent.idle_min, 0.1_f32}.max
                updates << {entity, agent.with_runtime(state: next_state, timer: dur, rng_state: rng), nil, nil}
              end
            else
              updates << {entity, agent.with_runtime(timer: timer, rng_state: rng), nil, nil}
            end
          in .wander?
            dx = agent.goal.x - pos.x
            dz = agent.goal.z - pos.z
            dist = ::Math.sqrt(dx * dx + dz * dz).to_f32
            if dist <= 0.35_f32 || timer <= 0_f32
              r1, rng = next_f32(rng)
              dur = agent.idle_min + r1 * {agent.idle_max - agent.idle_min, 0.1_f32}.max
              fb = entity[S::Flipbook3D]?.try(&.with_playback(frame: 0, playing: false))
              updates << {entity, agent.with_runtime(state: WanderAgent::State::Idle, timer: dur, rng_state: rng), nil, fb}
            else
              step = {agent.speed * dt, dist}.min
              nx = pos.x + (dx / dist) * step
              nz = pos.z + (dz / dist) * step
              resolved = collision.resolve_xz(w, V.new(nx, pos.y, nz), agent.radius, ignore: entity)
              gy = collision.sample_ground_y(w, resolved.x, resolved.z, pos.y)
              fb = entity[S::Flipbook3D]?.try do |f|
                row = dx.abs > dz.abs ? (dx < 0_f32 ? f.left_row : f.right_row) : (dz < 0_f32 ? f.up_row : f.down_row)
                f.with_playback(row: row, playing: true)
              end
              updates << {entity, agent.with_runtime(timer: timer, rng_state: rng), S::Transform3D.new(resolved.x, gy, resolved.z), fb}
            end
          end
        end

        updates.each do |(entity, agent, xform, fb)|
          entity << agent
          entity << xform if xform
          entity << fb if fb
        end
      end
    end

    private def next_f32(state : UInt32) : Tuple(Float32, UInt32)
      x = state == 0_u32 ? 2463534242_u32 : state
      x ^= x << 13
      x ^= x >> 17
      x ^= x << 5
      {(x & 0x00FF_FFFF_u32).to_f32 / 16777216.0_f32, x}
    end
  end
end
