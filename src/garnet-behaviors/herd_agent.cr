require "garnet-ecs"
require "garnet-math"
require "garnet-scene"
require "garnet-scene-data"

module Garnet::Behaviors
  # Pure data component for herd/flock creatures (e.g. hillside goats, sheep)
  # that graze, wander with soft boid cohesion & separation, and hop playfully.
  @[Garnet::SceneData::Component(id: "garnet.behavior.herd_agent", version: 1,
    label: "Herd Agent", category: "AI",
    description: "Grazing herd locomotion with cohesion, separation, and pasture bounds")]
  struct HerdAgent < Garnet::Component
    include Garnet::SceneData::Authored
    alias V = Garnet::Math::Vec3

    @[Garnet::SceneData::Property(label: "Herd Tag")]
    getter herd_tag : String = "default"

    @[Garnet::SceneData::Property(label: "Home")]
    getter home : V = V.new

    @[Garnet::SceneData::Property(min: 1.0, max: 80.0, label: "Pasture Radius")]
    getter pasture_radius : Float32 = 8.0_f32

    @[Garnet::SceneData::Property(min: 0.5, max: 30.0, label: "Cohesion Radius")]
    getter cohesion_radius : Float32 = 6.0_f32

    @[Garnet::SceneData::Property(min: 0.2, max: 10.0, label: "Separation Radius")]
    getter separation_radius : Float32 = 1.6_f32

    @[Garnet::SceneData::Property(min: 0.2, max: 15.0, label: "Speed")]
    getter speed : Float32 = 1.7_f32

    @[Garnet::SceneData::Property(min: 0.1, max: 5.0, label: "Collider Radius")]
    getter radius : Float32 = 0.45_f32

    # Runtime-owned velocity
    getter velocity : V = V.new

    def initialize(@herd_tag = "default", @home = V.new, @pasture_radius = 8.0_f32,
                   @cohesion_radius = 6.0_f32, @separation_radius = 1.6_f32,
                   @speed = 1.7_f32, @radius = 0.45_f32, @velocity = V.new)
    end

    def with_velocity(vel : V) : self
      HerdAgent.new(@herd_tag, @home, @pasture_radius, @cohesion_radius, @separation_radius,
        @speed, @radius, vel)
    end
  end

  # Swappable plugin driving `HerdAgent` flocking/grazing entities.
  class HerdAgentPlugin
    include Garnet::Plugin
    alias S = Garnet::Scene::Components
    alias V = Garnet::Math::Vec3

    @scene = Garnet::Scene.new

    def build(world : Garnet::World) : Nil
      world.resource(Garnet::Scene::CollisionWorld3D) { Garnet::Scene::CollisionWorld3D.new }
      world.schedule.add(:update, order: 15, name: "garnet.behaviors.herd_agent") do |w, seconds|
        dt = seconds.clamp(0_f32, 0.05_f32)
        next if dt <= 0_f32
        collision = w.resource(Garnet::Scene::CollisionWorld3D)

        members = [] of Tuple(Garnet::Entity, HerdAgent, V)
        w.query(HerdAgent, S::Transform3D) do |entity, agent, _|
          members << {entity, agent, @scene.world_position_3d(entity)} unless entity.dead?
        end
        next if members.empty?

        updates = [] of Tuple(Garnet::Entity, HerdAgent, S::Transform3D)
        members.each do |(entity, agent, pos)|
          coh_x = 0_f32
          coh_z = 0_f32
          coh_n = 0
          sep_x = 0_f32
          sep_z = 0_f32
          c2 = agent.cohesion_radius * agent.cohesion_radius
          s2 = agent.separation_radius * agent.separation_radius

          members.each do |(other, o_agent, opos)|
            next if other.same?(entity) || o_agent.herd_tag != agent.herd_tag
            dx = opos.x - pos.x
            dz = opos.z - pos.z
            d2 = dx * dx + dz * dz
            if d2 < c2 && d2 > 0.0001_f32
              coh_x += opos.x
              coh_z += opos.z
              coh_n += 1
            end
            if d2 < s2 && d2 > 0.0001_f32
              d = ::Math.sqrt(d2.to_f64).to_f32
              push = (agent.separation_radius - d) / agent.separation_radius
              sep_x -= (dx / d) * push * 2.5_f32
              sep_z -= (dz / d) * push * 2.5_f32
            end
          end

          steer_x = sep_x
          steer_z = sep_z
          if coh_n > 0
            steer_x += ((coh_x / coh_n) - pos.x) * 0.45_f32
            steer_z += ((coh_z / coh_n) - pos.z) * 0.45_f32
          end

          # Gentle pull back toward pasture home if outside pasture_radius
          hx = agent.home.x - pos.x
          hz = agent.home.z - pos.z
          hdist = ::Math.sqrt(hx * hx + hz * hz).to_f32
          if hdist > agent.pasture_radius && hdist > 0.001_f32
            steer_x += (hx / hdist) * 1.5_f32
            steer_z += (hz / hdist) * 1.5_f32
          end

          vx = agent.velocity.x * 0.85_f32 + steer_x * dt * 4.0_f32
          vz = agent.velocity.z * 0.85_f32 + steer_z * dt * 4.0_f32
          spd = ::Math.sqrt(vx * vx + vz * vz).to_f32
          if spd > agent.speed
            vx = (vx / spd) * agent.speed
            vz = (vz / spd) * agent.speed
          end

          desired = V.new(pos.x + vx * dt, pos.y, pos.z + vz * dt)
          resolved = collision.resolve_xz(w, desired, agent.radius, ignore: entity)
          gy = collision.sample_ground_y(w, resolved.x, resolved.z, pos.y)
          updates << {entity, agent.with_velocity(V.new(vx, 0_f32, vz)), S::Transform3D.new(resolved.x, gy, resolved.z)}
        end

        updates.each do |(entity, agent, xform)|
          entity << agent
          entity << xform
        end
      end
    end
  end
end
