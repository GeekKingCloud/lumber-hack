## Clarifying Questions

1. **QR Workflow Implementation**: Could you provide more details on the desired QR workflow for checkout/return flows? What specific functionalities are expected at each step?
2. **Persistence Layer Requirements**: What database technologies are you considering for the persistence layer, and are there any specific requirements or constraints for the database schema?
3. **Authentication and Authorization**: What authentication mechanisms are required, and how should role-based access control (RBAC) be implemented for different user types (e.g., members, staff, admin)?
4. **Background Job Infrastructure**: Can you specify the exact requirements for the overdue reminder infrastructure, including the expected frequency of reminders and the preferred communication channels (e.g., email, SMS)?
5. **Maintenance-Tracking Workflow**: What are the specific maintenance-tracking functionalities required, and how should they integrate with the overall system?
6. **API Versioning and Service Layering**: How do you envision the API versioning and service layering should be structured to support future scalability and maintainability?
7. **Frontend to API Integration**: Are there any specific requirements for how the frontend should interact with the API, such as expected response times or data formats?

## Risks & Unknowns

1. **Technology Stack Compatibility**: There is a risk that the chosen technologies for the persistence layer, authentication, and background job infrastructure may not integrate seamlessly with the existing codebase.
2. **Scalability Concerns**: As the system grows, there may be unforeseen scalability issues with the current architecture that could require significant refactoring.
3. **Compliance and Security Risks**: With features like authentication and user data handling, there may be compliance and security risks that need to be addressed.
4. **Integration Complexity**: Integrating the various components of the system, such as the frontend, API, and background jobs, could be more complex than anticipated.

## Scope & Timeline

- The project scope includes building a makerspace equipment checkout platform with specific functionalities like QR-based loans, reservations, overdue reminders, maintenance tracking, and an admin dashboard.
- The timeline for the project has not been provided, which is a critical piece of information needed to plan resource allocation and milestone setting.

## Technical Requirements

1. **End-to-End TypeScript Configuration**: Establish a TypeScript configuration that works across the monorepo for consistent type checking and build processes.
2. **Web App Entrypoint Wiring**: Complete the wiring of the web app's entrypoint to ensure it can boot correctly and connect to the API.
3. **API Build Pipeline**: Implement a build pipeline for the API to compile TypeScript code into a production-ready format.
4. **Shared Package Exports/Imports**: Ensure that the shared package is correctly exported and imported in other packages within the monorepo.
5. **Core Domain Model**: Define and implement the core domain model, including entities like Tools, Members, Loans, Reservations, Maintenance records, Reminder jobs, and Staff/admin roles.
6. **Persistence and Authentication Setup**: Choose and implement a database with migrations, an ORM, and an authentication provider with role-based access control.
7. **Vertical Slice Implementation**: Develop a real vertical slice of the system, focusing on the QR-based checkout process, active loan record creation, return flow, overdue status calculation, and staff dashboard read model.
8. **Test and Delivery Foundations**: Establish a testing strategy with unit, integration, and end-to-end tests, and set up CI/CD pipelines and deployment configurations.

## Business Requirements

1. **QR-Based Checkout System**: Implement a QR-based system for easy and quick checkout and return of equipment.
2. **Reservations and Overdue Reminders**: Enable users to make reservations and receive reminders for overdue equipment.
3. **Maintenance Tracking**: Provide a system for tracking equipment maintenance, including status updates and history.
4. **Admin Dashboard**: Develop an admin dashboard for staff to manage loans, reservations, and maintenance records.
5. **User Authentication and Authorization**: Implement a secure authentication system with role-based access control for different user types.