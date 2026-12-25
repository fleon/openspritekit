// A geometry modifier that places each copy of a `RepeatedMesh` itself, on
// systems with instancing (iOS 26) and without (Docs/RealityKit.md, "Copies
// before iOS 26"). Include it before, or instead of, <RealityKit/RealityKit.h>.
//
//   static void swayAt(realitykit::geometry_parameters p, uint copy) { ... }
//   MESH_COPIES(sway)
//
// makes `sway`, which asks the system for the copy's number, and `swayMerged`,
// which reads it from the mesh. `RepeatedMesh.modifier(named: "sway", in:)`
// takes the one the system can run.
#ifndef MESH_COPIES_H
#define MESH_COPIES_H

#ifdef REALITYKIT_TYPES_H_
#error "Include MeshCopies.h before <RealityKit/RealityKit.h>"
#endif

// Apple marks `instance_id` as iOS 26's, and Metal has no check at run time that
// lets an older target name it. Only that mark is lifted: uv2 to uv7 keep iOS 18's.
#include <RealityKit/RealityKitTypes.h>
#undef RK_AVAILABILITY_IOS_19
#define RK_AVAILABILITY_IOS_19
#undef RK_AVAILABILITY_MACOS_16
#define RK_AVAILABILITY_MACOS_16
#include <RealityKit/RealityKit.h>

#define MESH_COPIES(name) \
    [[visible]] void name(realitykit::geometry_parameters params) { name##At(params, params.geometry().instance_id()); } \
    [[visible]] void name##Merged(realitykit::geometry_parameters params) { name##At(params, uint(params.geometry().uv7().x + 0.5)); }

#endif
