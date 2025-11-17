package com.example.eventmanager.controller;

import com.example.eventmanager.model.mysql.Estoque;
import com.example.eventmanager.service.EstoqueService;
import org.springframework.dao.DataIntegrityViolationException;
import org.springframework.dao.EmptyResultDataAccessException;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.*;

import java.util.Map;
import java.util.List;

@RestController
@RequestMapping("/api/estoque")
public class EstoqueController {
    private final EstoqueService service;

    public EstoqueController(EstoqueService service) {
        this.service = service;
    }

    @GetMapping
    public List<Estoque> list() {
        return service.listAll();
    }

    @PostMapping
    public ResponseEntity<Estoque> create(@RequestBody Estoque e) {
        Estoque created = service.create(e);
        return ResponseEntity.ok(created);
    }

    @GetMapping("/{id}")
    public ResponseEntity<Estoque> get(@PathVariable("id") String id) {
        return service.findById(id)
                      .map(ResponseEntity::ok)
                      .orElseGet(() -> ResponseEntity.notFound().build());
    }

    @PutMapping("/{id}")
    public ResponseEntity<Estoque> update(@PathVariable("id") String id, @RequestBody Estoque e) {
        Estoque updated = service.update(id, e);
        return ResponseEntity.ok(updated);
    }

    // ---------- CORREÇÃO AQUI ----------
    @DeleteMapping("/{id}")
    public ResponseEntity<?> delete(@PathVariable("id") String id) {
        try {
            service.delete(id);
            return ResponseEntity.noContent().build(); // 204
        } catch (EmptyResultDataAccessException ex) {
            // item não existe
            return ResponseEntity.notFound().build();
        } catch (DataIntegrityViolationException ex) {
            // integridade referencial (FK) — conflito
            return ResponseEntity.status(409)
                    .body(Map.of("error", "conflict", "message", "Impossível remover: integridade referencial."));
        } catch (Exception ex) {
            ex.printStackTrace();
            return ResponseEntity.status(500)
                    .body(Map.of("error", "internal_server_error", "message", ex.getMessage()));
        }
    }
}
