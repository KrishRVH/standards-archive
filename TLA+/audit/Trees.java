package audit;

import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.Collections;
import java.util.Deque;
import java.util.HashSet;
import java.util.IdentityHashMap;
import java.util.List;
import java.util.Optional;
import java.util.Set;
import org.jspecify.annotations.NullMarked;
import tla2sany.semantic.ASTConstants;
import tla2sany.semantic.AssumeNode;
import tla2sany.semantic.InstanceNode;
import tla2sany.semantic.ModuleNode;
import tla2sany.semantic.OpApplNode;
import tla2sany.semantic.OpArgNode;
import tla2sany.semantic.OpDeclNode;
import tla2sany.semantic.OpDefNode;
import tla2sany.semantic.SemanticNode;
import tla2sany.semantic.SymbolNode;
import tla2sany.semantic.TheoremNode;
import tla2sany.semantic.UseOrHideNode;

/// Queries over SANY's semantic tree.
@NullMarked
final class Trees {
  /// Not instantiable.
  private Trees() {}

  /// Every node under a root, the root first, each once, including the bodies of LAMBDA expressions
  /// passed as operator arguments.
  ///
  /// @param root the node to start from
  /// @return the nodes in depth-first order
  static List<SemanticNode> nodes(SemanticNode root) {
    List<SemanticNode> out = new ArrayList<>();
    Set<SemanticNode> seen = Collections.newSetFromMap(new IdentityHashMap<>());
    Deque<SemanticNode> stack = new ArrayDeque<>();
    stack.push(root);
    while (!stack.isEmpty()) {
      SemanticNode node = stack.pop();
      if (!seen.add(node)) {
        continue;
      }
      out.add(node);
      if (node instanceof OpArgNode argument
          && argument.getOp() instanceof OpDefNode lambda
          && lambda.getName().toString().equals("LAMBDA")) {
        stack.push(lambda.getBody());
      }
      SemanticNode[] children = node.getChildren();
      if (children == null) {
        continue;
      }
      for (int index = children.length - 1; index >= 0; index--) {
        if (children[index] != null) {
          stack.push(children[index]);
        }
      }
    }
    return out;
  }

  /// Whether a node's text is in a module.
  ///
  /// @param node a node
  /// @param module the module
  /// @return whether SANY locates the node in the module
  static boolean in(SemanticNode node, ModuleNode module) {
    return module.getName().toString().equals(node.getLocation().source());
  }

  /// The operator definitions a module writes itself, without imported, instantiated, or built-in
  /// ones.
  ///
  /// @param module the module
  /// @return the definitions in source order
  static List<OpDefNode> definitions(ModuleNode module) {
    List<OpDefNode> out = new ArrayList<>();
    for (OpDefNode definition : module.getOpDefs()) {
      if (definition.getKind() == ASTConstants.UserDefinedOpKind
          && definition.getSource().equals(definition)
          && in(definition, module)) {
        out.add(definition);
      }
    }
    return out;
  }

  /// The constants a module declares itself.
  ///
  /// @param module the module
  /// @return the declarations
  static List<OpDeclNode> constants(ModuleNode module) {
    return List.of(module.getConstantDecls()).stream()
        .filter(declaration -> in(declaration, module))
        .toList();
  }

  /// The variables a module declares itself.
  ///
  /// @param module the module
  /// @return the declarations
  static List<OpDeclNode> variables(ModuleNode module) {
    return List.of(module.getVariableDecls()).stream()
        .filter(declaration -> in(declaration, module))
        .toList();
  }

  /// The theorems a module states itself.
  ///
  /// @param module the module
  /// @return the theorems
  static List<TheoremNode> theorems(ModuleNode module) {
    return List.of(module.getTheorems()).stream().filter(theorem -> in(theorem, module)).toList();
  }

  /// The assumptions a module states itself.
  ///
  /// @param module the module
  /// @return the assumptions
  static List<AssumeNode> assumptions(ModuleNode module) {
    return List.of(module.getAssumptions()).stream()
        .filter(assumption -> in(assumption, module))
        .toList();
  }

  /// The top-level instances a module writes itself.
  ///
  /// @param module the module
  /// @return the instances
  static List<InstanceNode> instances(ModuleNode module) {
    return List.of(module.getInstances()).stream()
        .filter(instance -> in(instance, module))
        .toList();
  }

  /// The top-level USE and HIDE statements a module writes itself.
  ///
  /// @param module the module
  /// @return the statements
  static List<UseOrHideNode> uses(ModuleNode module) {
    List<UseOrHideNode> out = new ArrayList<>();
    for (SemanticNode node : module.getTopLevel()) {
      if (node instanceof UseOrHideNode use && in(use, module)) {
        out.add(use);
      }
    }
    return out;
  }

  /// A definition visible in a module, by name.
  ///
  /// @param module the module
  /// @param name the definition's name
  /// @return the definition, if the module defines or imports one with that name
  static Optional<OpDefNode> definition(ModuleNode module, String name) {
    for (OpDefNode definition : module.getOpDefs()) {
      if (definition.getName().toString().equals(name)) {
        return Optional.of(definition);
      }
    }
    return Optional.empty();
  }

  /// The qualified name of a definition: the module that writes it and its name there. A definition
  /// that an INSTANCE brings in has the qualified name of the definition it instantiates.
  ///
  /// @param definition a user-defined operator
  /// @return its qualified name
  static QualifiedName qualifiedName(OpDefNode definition) {
    OpDefNode source = definition.getSource();
    return new QualifiedName(source.getLocation().source(), source.getName().toString());
  }

  /// The qualified name of a declaration.
  ///
  /// @param declaration a constant or variable declaration
  /// @return its qualified name
  static QualifiedName qualifiedName(OpDeclNode declaration) {
    return new QualifiedName(declaration.getLocation().source(), declaration.getName().toString());
  }

  /// The name of an operator application's operator.
  ///
  /// @param node a node
  /// @return the operator's name, or the empty string for a node that applies no operator
  static String operator(SemanticNode node) {
    return node instanceof OpApplNode apply ? apply.getOperator().getName().toString() : "";
  }

  /// The operands of an operator application.
  ///
  /// @param node a node
  /// @return the operands, or none for a node that applies no operator
  static List<SemanticNode> operands(SemanticNode node) {
    return node instanceof OpApplNode apply ? List.of(apply.getArgs()) : List.of();
  }

  /// The user-defined operator a node applies to no arguments.
  ///
  /// @param node a node
  /// @return the operator, if the node is a bare reference to one
  static Optional<OpDefNode> reference(SemanticNode node) {
    if (node instanceof OpApplNode apply
        && apply.getArgs().length == 0
        && apply.getOperator() instanceof OpDefNode definition
        && definition.getKind() == ASTConstants.UserDefinedOpKind) {
      return Optional.of(definition);
    }
    return Optional.empty();
  }

  /// Whether a definition is the one its module writes, as that module and every module that
  /// extends it see it, rather than a copy an INSTANCE makes with its substitutions.
  ///
  /// @param definition a user-defined operator
  /// @return whether the definition is not an instance's copy
  static boolean direct(OpDefNode definition) {
    return definition.getSource().equals(definition);
  }

  /// The constant or definition that a node refers to without arguments.
  ///
  /// @param node a node
  /// @return the constant or definition, if the node is a bare reference to one
  static Optional<SymbolNode> symbol(SemanticNode node) {
    if (node instanceof OpApplNode apply
        && apply.getArgs().length == 0
        && apply.getOperator() instanceof OpDeclNode declaration
        && declaration.getKind() == ASTConstants.ConstantDeclKind) {
      return Optional.of(declaration);
    }
    return reference(node).map(definition -> definition);
  }

  /// The qualified names of a definition and of every definition it uses, directly or through
  /// others, instances' substitutions included.
  ///
  /// @param definition a user-defined operator
  /// @return the qualified names
  static Set<QualifiedName> dependencies(OpDefNode definition) {
    Set<QualifiedName> names = new HashSet<>();
    Set<OpDefNode> seen = Collections.newSetFromMap(new IdentityHashMap<>());
    Deque<OpDefNode> pending = new ArrayDeque<>();
    pending.push(definition);
    while (!pending.isEmpty()) {
      OpDefNode current = pending.pop();
      if (!seen.add(current)) {
        continue;
      }
      names.add(qualifiedName(current));
      for (SemanticNode node : nodes(current.getBody())) {
        if (node instanceof OpApplNode apply
            && apply.getOperator() instanceof OpDefNode used
            && used.getKind() == ASTConstants.UserDefinedOpKind) {
          pending.push(used);
        }
        if (node instanceof OpArgNode argument
            && argument.getOp() instanceof OpDefNode used
            && used.getKind() == ASTConstants.UserDefinedOpKind) {
          pending.push(used);
        }
      }
    }
    return names;
  }

  /// The user-defined operator a node applies, with or without arguments.
  ///
  /// @param node a node
  /// @return the operator, if the node applies one
  static Optional<OpDefNode> applied(SemanticNode node) {
    if (node instanceof OpApplNode apply
        && apply.getOperator() instanceof OpDefNode definition
        && definition.getKind() == ASTConstants.UserDefinedOpKind) {
      return Optional.of(definition);
    }
    return Optional.empty();
  }

  /// Whether a node is a bare reference to a definition.
  ///
  /// @param node a node
  /// @param name the definition's qualified name
  /// @return whether the node applies that definition to no arguments
  static boolean refersTo(SemanticNode node, QualifiedName name) {
    return reference(node).map(definition -> qualifiedName(definition).equals(name)).orElse(false);
  }

  /// Splits a formula into the operands of its top-level conjunctions, infix or bulleted.
  ///
  /// @param node a formula
  /// @return the conjuncts, or the formula itself
  static List<SemanticNode> conjuncts(SemanticNode node) {
    return split(node, Set.of("\\land", "$ConjList"));
  }

  /// Splits a formula into the operands of its top-level disjunctions, infix or bulleted, and the
  /// bodies of bounded existential quantifiers.
  ///
  /// @param node a formula
  /// @return the disjuncts
  static List<SemanticNode> disjuncts(SemanticNode node) {
    return split(node, Set.of("\\lor", "$DisjList", "$BoundedExists"));
  }

  /// Splits a formula at the given operators, recursively.
  ///
  /// @param node a formula
  /// @param operators the operators to split at
  /// @return the operands that apply none of them
  private static List<SemanticNode> split(SemanticNode node, Set<String> operators) {
    if (!operators.contains(operator(node))) {
      return List.of(node);
    }
    List<SemanticNode> out = new ArrayList<>();
    for (SemanticNode operand : operands(node)) {
      out.addAll(split(operand, operators));
    }
    return out;
  }

  /// The name of a symbol that may be absent.
  ///
  /// @param symbol a symbol, if there is one
  /// @return its name, or "ASSUME" for none
  static String name(Optional<? extends SymbolNode> symbol) {
    return symbol.map(Trees::name).orElse("ASSUME");
  }

  /// The name of a symbol.
  ///
  /// @param symbol a symbol
  /// @return its name
  static String name(SymbolNode symbol) {
    return symbol.getName().toString();
  }
}
