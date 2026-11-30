require "garnet-ecs"
require "garnet-math"
require "garnet-scene"
require "garnet-scene-data"

module Garnet::Behaviors
  # Pure data component for coastal birds / perched fliers (e.g. seagulls) that
  # perch, spook when approached by players or predators, soar in thermal
  # circles, and swoop down to land on authored perches.
  @[Garnet::SceneData::Component(id: "garnet.behavior.perch_flier", version: 1,
    label: "Perch Flier", category: "AI",
    description: "Bird behavior: perch, spook on approach, thermal soar, and swoop-land between perches")]
  struct PerchFlier < Garnet::Component
    include Garnet::SceneData::Authored
    alias V = Garnet::Math::Vec3

    enum State
      Perched
      Takeoff
      Soar
      Land
    end

    @[Garnet::SceneData::Property(label: "Perches")]
    getter perches : Array(V) = [] of V

    @[Garnet::SceneData::Property(min: 0.5, max: 30.0, label: "Spook Radius")]
    getter spook_radius : Float32 = 4.2_f32

    @[Garnet::SceneData::Property(min: 2.0, max: 60.0, label: "Cruise Height")]
    getter cruise_height : Float32 = 9.5_f32

    @[Garnet::SceneData::Property(min: 2.0, max: 50.0, label: "Orbit Radius")]
    getter orbit_radius : Float32 = 8.5_f32

    @[Garnet::SceneData::Property(min: 1.0, max: 30.0, label: "Fly Speed")]
    getter fly_speed : Float32 = 7.5_f32

    @[Garnet::SceneData::Property(min: 0.0, max: 1000000.0, label: "Seed")]
    getter seed : Int32 = 77

    # Runtime-owned state
    getter state : State = State::Perched
    getter perch_index : Int32 = 0
    getter timer : Float32 = 4.0_f32
    getter orbit_angle : Float32 = 0.0_f32
    getter orbit_center : V = V.new

    def initialize(@perches = [] of V, @spook_radius = 4.2_f32, @cruise_height = 9.5_f32,
                   @orbit_radius = 8.5_f32, @fly_speed = 7.5_f32, @seed = 77,
                   @state = State::Perched, @perch_index = 0, @timer = 4.0_f32,
                   @orbit_angle = 0.0_f32, @orbit_center = V.new)
    end

    def with_runtime(*, state : State = @state, perch_index : Int32 = @perch_index,
                     timer : Float32 = @timer, orbit_angle : Float32 = @orbit_angle,
                     orbit_center : V = @orbit_center) : self
      PerchFlier.new(@perches, @spook_radius, @cruise_height, @orbit_radius, @fly_speed, @seed,
        state, perch_index, timer, orbit_angle, orbit_center)
    end
  end

  # Swappable plugin driving `PerchFlier` bird entities.
  class PerchFlierPlugin
    include Garnet::Plugin
    alias S = Garnet::Scene::Components
    alias V = Garnet::Math::Vec3

    @scene = Garnet::Scene.new

    def build(world : Garnet::World) : Nil
      world.schedule.add(:update, order: 14, name: "garnet.behaviors.perch_flier") do |w, seconds|
        dt = seconds.clamp(0_f32, 0.05_f32)
        next if dt <= 0_f32

        spookers = [] of V
        w.query(S::CharacterController3D, S::Transform3D) do |e, _, _|
          spookers << @scene.world_position_3d(e) unless e.dead?
        end

        updates = [] of Tuple(Garnet::Entity, PerchFlier, S::Transform3D?, S::Flipbook3D?)
        w.query(PerchFlier, S::Transform3D) do |entity, bird, _|
          next if entity.dead?
          pos = @scene.world_position_3d(entity)
          timer = bird.timer - dt

          case bird.state
          in .perched?
            sr2 = bird.spook_radius * bird.spook_radius
            spooked = spookers.any? do |sp|
              dx = sp.x - pos.x
              dz = sp.z - pos.z
              dx * dx + dz * dz <= sr2
            end
            if spooked || timer <= 0_f32
              updates << {entity, bird.with_runtime(state: PerchFlier::State::Takeoff, timer: 1.4_f32, orbit_center: pos), nil, nil}
            else
              updates << {entity, bird.with_runtime(timer: timer), nil, nil}
            end
          in .takeoff?
            target_y = bird.orbit_center.y + bird.cruise_height
            ny = pos.y + {bird.fly_speed * 0.75_f32 * dt, target_y - pos.y}.min
            angle = bird.orbit_angle + dt * 1.1_f32
            nx = pos.x + ::Math.cos(angle.to_f64).to_f32 * bird.fly_speed * 0.6_f32 * dt
            nz = pos.z + ::Math.sin(angle.to_f64).to_f32 * bird.fly_speed * 0.6_f32 * dt
            next_state = (ny >= target_y - 0.3_f32 || timer <= 0_f32) ? PerchFlier::State::Soar : PerchFlier::State::Takeoff
            next_timer = next_state.soar? ? 5.5_f32 : timer
            fb = entity[S::Flipbook3D]?.try(&.with_playback(playing: true))
            updates << {entity, bird.with_runtime(state: next_state, timer: next_timer, orbit_angle: angle), S::Transform3D.new(nx, ny, nz), fb}
          in .soar?
            angular = bird.fly_speed / {bird.orbit_radius, 1.0_f32}.max
            angle = bird.orbit_angle + angular * dt
            nx = bird.orbit_center.x + ::Math.cos(angle.to_f64).to_f32 * bird.orbit_radius
            nz = bird.orbit_center.z + ::Math.sin(angle.to_f64).to_f32 * bird.orbit_radius
            ny = bird.orbit_center.y + bird.cruise_height + ::Math.sin((angle * 2.0_f32).to_f64).to_f32 * 0.6_f32
            if timer <= 0_f32 && !bird.perches.empty?
              next_idx = (bird.perch_index + 1) % bird.perches.size
              updates << {entity, bird.with_runtime(state: PerchFlier::State::Land, perch_index: next_idx, timer: 4.0_f32, orbit_angle: angle), S::Transform3D.new(nx, ny, nz), nil}
            else
              updates << {entity, bird.with_runtime(timer: timer, orbit_angle: angle), S::Transform3D.new(nx, ny, nz), nil}
            end
          in .land?
            goal = bird.perches.empty? ? bird.orbit_center : bird.perches[bird.perch_index.clamp(0, bird.perches.size - 1)]
            dx = goal.x - pos.x
            dy = goal.y - pos.y
            dz = goal.z - pos.z
            dist = ::Math.sqrt(dx * dx + dy * dy + dz * dz).to_f32
            if dist <= 0.35_f32 || timer <= 0_f32
              fb = entity[S::Flipbook3D]?.try(&.with_playback(frame: 0, playing: false))
              updates << {entity, bird.with_runtime(state: PerchFlier::State::Perched, timer: 5.0_f32), S::Transform3D.new(goal.x, goal.y, goal.z), fb}
            else
              step = {bird.fly_speed * dt, dist}.min
              nx = pos.x + (dx / dist) * step
              ny = pos.y + (dy / dist) * step
              nz = pos.z + (dz / dist) * step
              updates << {entity, bird.with_runtime(timer: timer), S::Transform3D.new(nx, ny, nz), nil}
            end
          end
        end

        updates.each do |(entity, bird, xform, fb)|
          entity << bird
          entity << xform if xform
          entity << fb if fb
        end
      end
    end
  end
end
